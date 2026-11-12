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
            if !session.isRunning { session.startRunning() }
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
            lowerFrameRate(device)
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        configured = true
    }

    /// 實測 Vision 分析每次約 2.7ms（M4），每秒 1 次只佔約 0.6% CPU；
    /// 主要耗電來自攝影機本身，所以把畫格率降到硬體允許的最低值（目標 5 fps，預設是 30 fps）。
    private func lowerFrameRate(_ device: AVCaptureDevice, target: Double = 5) {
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
        guard (try? device.lockForConfiguration()) != nil else { return }
        device.activeVideoMinFrameDuration = duration
        device.activeVideoMaxFrameDuration = duration
        device.unlockForConfiguration()
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate（在 queue 上執行）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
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
