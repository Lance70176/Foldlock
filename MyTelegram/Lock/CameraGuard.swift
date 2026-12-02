import AVFoundation
import Vision

/// 用攝影機 + Vision 在本機偵測人臉數量；連續一段時間看到 ≥ 2 張臉就呼叫 onMultipleFaces。
/// 影像不存檔、不上傳，只在記憶體中逐格分析。
final class CameraGuard: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Permission { case granted, denied, notDetermined }

    /// 幾張臉以上視為「有其他人」
    var faceThreshold = 2
    /// 需要連續看到多久才觸發，避免一閃而過的誤判
    var requiredDuration: TimeInterval = 1.5
    /// 自適應取樣：平常每 5 秒分析一次（省資源）；疑似有多人時加速到每 0.25 秒確認
    var idleInterval: TimeInterval = 5.0
    var confirmInterval: TimeInterval = 0.25
    /// 加強模式：同時偵測上半身，抓得到側臉或背對鏡頭的人
    var detectBodies = true

    /// 在主執行緒呼叫
    var onMultipleFaces: (() -> Void)?
    /// 目前偵測到的臉數（主執行緒；設定頁顯示用）
    var onFaceCount: ((Int) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "MyTelegram.CameraGuard")
    private var configured = false
    private var device: AVCaptureDevice?
    /// 量測實際畫格率（診斷用：確認降幀有生效）
    private var fpsWindowStart: Date?
    private var fpsFrames = 0
    private var fpsLogged = false
    private var lastAnalysis = Date.distantPast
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

    var isRunning: Bool { session.isRunning }

    func start() {
        guard Self.permission == .granted else { return }
        queue.async { [self] in
            if !configured { configure() }
            multiSince = nil
            guard !session.isRunning else { return }
            // preset 會在 startRunning 時把畫格率重設回預設（30 fps）；
            // 持有設定鎖跨過 startRunning、啟動後再設一次，才能讓低畫格率真的生效
            let locked = (try? device?.lockForConfiguration()) != nil
            session.startRunning()
            if locked, let device { applyLowFrameRate(device) }
            if locked { device?.unlockForConfiguration() }
            fpsWindowStart = nil
            fpsFrames = 0
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            multiSince = nil
        }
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

    /// 主要耗電來自攝影機本身（相機服務、ISP 全速跑），平常每 5 秒才分析一格，
    /// 所以把畫格率壓到硬體允許的最低值（目標 2 fps；內建 FaceTime HD 每種格式最低都是 15 fps，
    /// 實測舊寫法 23 fps → 15 fps）。呼叫端須持有 lockForConfiguration。
    private func applyLowFrameRate(_ device: AVCaptureDevice, target: Double = 2) {
        let ranges = device.activeFormat.videoSupportedFrameRateRanges
        // 只用硬體確實支援的值；設定不支援的畫格率 AVFoundation 會直接丟例外
        let duration: CMTime
        if ranges.contains(where: { $0.minFrameRate <= target && target <= $0.maxFrameRate }) {
            duration = CMTime(value: 1, timescale: CMTimeScale(target))
        } else if let slowest = ranges.min(by: { $0.minFrameRate < $1.minFrameRate }) {
            duration = slowest.maxFrameDuration
        } else {
            return
        }
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
    }

    /// 每次啟動後量 10 秒實際畫格率，寫一次紀錄（只記第一次）
    private func measureFrameRate(_ now: Date) {
        guard !fpsLogged else { return }
        guard let begin = fpsWindowStart else { fpsWindowStart = now; return }
        fpsFrames += 1
        let elapsed = now.timeIntervalSince(begin)
        if elapsed >= 10 {
            fpsLogged = true
            NSLog("CameraGuard: 實測畫格率 %.1f fps", Double(fpsFrames) / elapsed)
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate（在 queue 上執行）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        measureFrameRate(now)
        let interval = multiSince == nil ? idleInterval : confirmInterval
        guard now.timeIntervalSince(lastAnalysis) >= interval,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now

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
        let faces = max(faceCount, bodyCount)

        DispatchQueue.main.async { [weak self] in self?.onFaceCount?(faces) }

        if faces >= faceThreshold {
            if multiSince == nil { multiSince = now }
            if let since = multiSince, now.timeIntervalSince(since) >= requiredDuration {
                multiSince = nil
                DispatchQueue.main.async { [weak self] in self?.onMultipleFaces?() }
            }
        } else {
            multiSince = nil
        }
    }
}
