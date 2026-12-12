import AVFoundation
import Vision

/// 用攝影機 + Vision 在本機偵測人臉數量；連續一段時間看到 ≥ 2 張臉就呼叫 onMultipleFaces。
/// 影像不存檔、不上傳，只在記憶體中逐格分析。
///
/// 間歇拍照（與 AppGate 同一套）：鏡頭只要開著，WindowServer 就多吃約 40% CPU
/// （三螢幕實測 5–10% → 45–55%，切 App 會卡），跟畫格率無關。所以平常不讓鏡頭一直開著，
/// 而是每隔 idleInterval 開一次、分析一格就關；只有那一格疑似多人時才保持開啟、加速確認。
final class CameraGuard: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Permission { case granted, denied, notDetermined }

    /// 幾張臉以上視為「有其他人」
    var faceThreshold = 2
    /// 需要連續看到多久才觸發，避免一閃而過的誤判
    var requiredDuration: TimeInterval = 1.5
    /// 兩次拍照之間鏡頭關閉的時間；疑似有多人時鏡頭保持開啟，每 confirmInterval 確認一次。
    /// 每開一次鏡頭 WindowServer 就會高負載約 5 秒（鏡頭實際只開 1.4 秒，隱私指示燈會多亮幾秒），
    /// 所以間隔太短等於沒省：AppGate 實測 5 秒 → 43%、30 秒 → 18%（持續開 45–55%、不開 5–9%）
    var idleInterval: TimeInterval = 30.0
    var confirmInterval: TimeInterval = 0.25
    /// 鏡頭剛開的前幾格曝光還沒穩定（偏暗），等這麼久才分析
    var warmup: TimeInterval = 0.5
    /// 開鏡頭後這麼久都沒拿到可分析的畫格（鏡頭被別的 App 佔用等）就放棄這一輪
    var burstTimeout: TimeInterval = 4.0
    /// 加強模式：同時偵測上半身，抓得到側臉或背對鏡頭的人
    var detectBodies = true

    /// 在主執行緒呼叫
    var onMultipleFaces: (() -> Void)?
    /// 目前偵測到的臉數（主執行緒；設定頁顯示用）
    var onFaceCount: ((Int) -> Void)?

    private let session = AVCaptureSession()
    /// 狀態與畫格分析都在這條佇列上
    private let queue = DispatchQueue(label: "MyTelegram.CameraGuard")
    /// startRunning／stopRunning 會阻塞，而且不能在畫格 callback 的佇列上呼叫 stopRunning，另開一條
    private let sessionQueue = DispatchQueue(label: "MyTelegram.CameraGuard.session")
    private var configured = false
    private var device: AVCaptureDevice?

    /// start() 之後為 true；stop() 之後排程中的拍照全部作廢（用 generation 判斷）
    private var active = false
    private var generation = 0
    /// 這一輪鏡頭開啟的時間；nil 表示鏡頭關著、在等下一輪
    private var burstStart: Date?
    private var lastAnalysis = Date.distantPast
    /// 上一次真的拍到並分析完的時間（跨 stop()／start() 保留）
    private var lastSnapshot = Date.distantPast
    private var multiSince: Date?

    static var permission: Permission {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .granted
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    static func requestPermission() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// 鏡頭此刻是否開著（間歇拍照下大部分時間是 false）
    var isRunning: Bool { session.isRunning }

    func start() {
        guard Self.permission == .granted else { return }
        queue.async { [self] in
            guard !active else { return }
            active = true
            generation += 1
            multiSince = nil
            // App 每次回到前景都會呼叫 start()。距離上次拍照不到 idleInterval 就不重拍，
            // 等滿了再拍：不然來回切 App 時每次都開鏡頭，剛好在切換那一刻讓 WindowServer 忙 5 秒
            let gen = generation
            let wait = idleInterval - Date().timeIntervalSince(lastSnapshot)
            if wait > 0 {
                queue.asyncAfter(deadline: .now() + wait) { [self] in beginBurst(gen) }
            } else {
                beginBurst(gen)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            guard active else { return }
            active = false
            generation += 1
            multiSince = nil
            burstStart = nil
            sessionQueue.async { [self] in
                if session.isRunning { session.stopRunning() }
            }
        }
    }

    // MARK: - 間歇拍照（都在 queue 上執行）

    private func beginBurst(_ gen: Int) {
        guard active, gen == generation else { return }
        burstStart = Date()
        sessionQueue.async { [self] in
            if !configured { configure() }
            guard !session.isRunning else { return }
            // preset 會在 startRunning 時把畫格率重設回預設（30 fps）；
            // 持有設定鎖跨過 startRunning、啟動後再設一次，才能讓低畫格率真的生效
            let locked = (try? device?.lockForConfiguration()) != nil
            session.startRunning()
            if locked, let device { applyLowFrameRate(device) }
            if locked { device?.unlockForConfiguration() }
        }
        // 一直沒拿到畫格就放棄這一輪，免得鏡頭卡在開啟狀態
        queue.asyncAfter(deadline: .now() + burstTimeout) { [self] in
            guard active, gen == generation, multiSince == nil,
                  let begin = burstStart, Date().timeIntervalSince(begin) >= burstTimeout - 0.1 else { return }
            endBurst()
        }
    }

    /// 關鏡頭，idleInterval 後再拍下一張
    private func endBurst() {
        burstStart = nil
        multiSince = nil
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
        let gen = generation
        queue.asyncAfter(deadline: .now() + idleInterval) { [self] in beginBurst(gen) }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        if let device = AVCaptureDevice.default(for: .video),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
            self.device = device
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        configured = true
    }

    /// 把畫格率壓到硬體允許的最低值（目標 2 fps；內建 FaceTime HD 每種格式最低都是 15 fps）。
    /// 呼叫端須持有 lockForConfiguration。
    private func applyLowFrameRate(_ device: AVCaptureDevice, target: Double = 2) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        // 只用硬體確實支援的值；設定不支援的畫格率 AVFoundation 會直接丟例外
        let duration: CMTime
        if ranges.contains(where: { $0.minFrameRate <= target && target <= $0.maxFrameRate }) {
            duration = CMTime(value: 1, timescale: CMTimeScale(target))
        } else if let slowest = ranges.min(by: { $0.minFrameRate < $1.minFrameRate }) {
            duration = slowest.maxFrameDuration // 最慢的可用畫格率
        } else {
            return
        }
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate（在 queue 上執行）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        // burstStart 為 nil＝這一輪已經結束，鏡頭正在關，多出來的畫格丟掉
        guard active, let begin = burstStart else { return }
        let now = Date()
        if multiSince == nil {
            guard now.timeIntervalSince(begin) >= warmup else { return }
        } else {
            guard now.timeIntervalSince(lastAnalysis) >= confirmInterval else { return }
        }
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now
        lastSnapshot = now

        let faces = countPeople(pixels)
        DispatchQueue.main.async { [weak self] in self?.onFaceCount?(faces) }

        guard faces >= faceThreshold else {
            endBurst()
            return
        }
        // 疑似多人：鏡頭保持開啟，連續確認
        if multiSince == nil { multiSince = now }
        if let since = multiSince, now.timeIntervalSince(since) >= requiredDuration {
            DispatchQueue.main.async { [weak self] in self?.onMultipleFaces?() }
            endBurst()
        }
    }

    private func countPeople(_ pixels: CVPixelBuffer) -> Int {
        // Vision 會自動使用 Neural Engine / GPU，CPU 負擔很低
        let faceRequest = VNDetectFaceRectanglesRequest()
        var requests: [VNRequest] = [faceRequest]
        let bodyRequest = VNDetectHumanRectanglesRequest()
        if detectBodies {
            bodyRequest.upperBodyOnly = true
            requests.append(bodyRequest)
        }
        try? VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform(requests)

        // 過濾掉太小（很遠或背景海報）的偵測框
        let faceCount = (faceRequest.results ?? []).filter { $0.boundingBox.width > 0.04 }.count
        let bodyCount = detectBodies
            ? (bodyRequest.results ?? []).filter { $0.boundingBox.width > 0.08 }.count
            : 0
        // 同一個人臉和身體都會被偵測到，所以取較大值而不是相加
        return max(faceCount, bodyCount)
    }
}
