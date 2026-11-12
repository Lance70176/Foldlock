import AppKit
import AVFoundation
import CoreImage
import Security
import Vision

/// 臉部解鎖（使用者自願開啟）。
///
/// macOS 沒有「認出是誰」的系統 API，這裡用 Vision 偵測人臉、裁出臉部，再算通用影像特徵（feature print）
/// 跟登錄時的特徵比距離。Mac 鏡頭沒有深度感測，**照片可能騙過**——設定頁會清楚標示。
/// 只在本機運算；登錄的是特徵向量（存在 Keychain），不存照片。

// MARK: - 鏡頭

/// 臉部解鎖用的鏡頭：每隔 interval 秒交一張畫面給 onFrame（在背景佇列）
final class FaceCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    var interval: TimeInterval = 0.3
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let queue = DispatchQueue(label: "MyTG.FaceCamera")
    private var configured = false
    private var last = Date.distantPast

    func start() {
        queue.async { [self] in
            if !configured { configure() }
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() {
        configured = true
        session.beginConfiguration()
        session.sessionPreset = .vga640x480
        if let device = AVCaptureDevice.default(for: .video),
           let input = try? AVCaptureDeviceInput(device: device),
           session.canAddInput(input) {
            session.addInput(input)
        }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(last) >= interval,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        last = now
        onFrame?(pixels)
    }
}

// MARK: - 特徵

enum FacePrint {
    struct Result {
        let faceCount: Int
        let print: VNFeaturePrintObservation?
    }

    /// 偵測人臉；剛好一張且夠大時，裁出臉部算特徵
    static func analyze(_ pixels: CVPixelBuffer) -> Result {
        let detect = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, options: [:])
        try? handler.perform([detect])
        let faces = (detect.results ?? []).filter { $0.boundingBox.width > 0.06 }
        guard faces.count == 1, let face = faces.first, face.boundingBox.width > 0.14 else {
            return Result(faceCount: faces.count, print: nil)
        }
        let image = CIImage(cvPixelBuffer: pixels)
        let w = image.extent.width, h = image.extent.height
        var box = CGRect(x: face.boundingBox.minX * w, y: face.boundingBox.minY * h,
                         width: face.boundingBox.width * w, height: face.boundingBox.height * h)
        box = box.insetBy(dx: -box.width * 0.12, dy: -box.height * 0.12).intersection(image.extent)
        let crop = image.cropped(to: box)
        let fp = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(ciImage: crop, options: [:]).perform([fp])
        return Result(faceCount: 1, print: fp.results?.first)
    }

    static func distance(_ a: VNFeaturePrintObservation, _ b: VNFeaturePrintObservation) -> Float? {
        var d: Float = 0
        do { try a.computeDistance(&d, to: b) } catch { return nil }
        return d
    }

    /// 跟登錄的特徵裡最接近的那個
    static func nearest(_ p: VNFeaturePrintObservation, in templates: [VNFeaturePrintObservation]) -> Float? {
        templates.compactMap { distance(p, $0) }.min()
    }
}

// MARK: - 登錄資料（Keychain）

enum FaceTemplateStore {
    private static let service = "MyTG.faceUnlock"
    private static let account = "templates"
    /// 登錄時幾張樣本彼此的平均距離：用來定門檻
    static let baselineKey = "applock.faceBaseline"

    static var isEnrolled: Bool { !load().isEmpty }

    static func save(_ prints: [VNFeaturePrintObservation], baseline: Float) throws {
        let blobs = try prints.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        let data = try JSONEncoder().encode(blobs)
        clear()
        let q: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let st = SecItemAdd(q as CFDictionary, nil)
        guard st == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(st)) }
        UserDefaults.standard.set(Double(baseline), forKey: baselineKey)
    }

    static func load() -> [VNFeaturePrintObservation] {
        let q: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
            kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let blobs = try? JSONDecoder().decode([Data].self, from: data) else { return [] }
        return blobs.compactMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: $0) }
    }

    static func clear() {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(q as CFDictionary)
        UserDefaults.standard.removeObject(forKey: baselineKey)
    }

    static var baseline: Float { Float(UserDefaults.standard.double(forKey: baselineKey)) }
}

// MARK: - 辨識（鎖定畫面用）

/// 鎖定時比對：只有一張臉、連續 2 次距離低於門檻才算認出；20 秒沒認出就停
@MainActor
final class FaceRecognizer {
    private let camera = FaceCamera()
    private var templates: [VNFeaturePrintObservation] = []
    private var threshold: Float = 0
    private var hits = 0
    private var deadline = Date()
    private var running = false

    var onMatch: (() -> Void)?
    var onStatus: ((String?) -> Void)?

    func start(threshold: Float) {
        guard !running else { return }
        templates = FaceTemplateStore.load()
        guard !templates.isEmpty else { return }
        self.threshold = threshold
        hits = 0
        deadline = Date().addingTimeInterval(20)
        running = true
        onStatus?(L("正在辨識臉孔…"))
        let templates = self.templates
        camera.onFrame = { [weak self] pixels in
            let r = FacePrint.analyze(pixels)
            let d = r.print.flatMap { FacePrint.nearest($0, in: templates) }
            Task { @MainActor in self?.handle(faceCount: r.faceCount, distance: d) }
        }
        camera.start()
    }

    func stop() {
        guard running else { return }
        running = false
        camera.onFrame = nil
        camera.stop()
        onStatus?(nil)
    }

    private func handle(faceCount: Int, distance: Float?) {
        guard running else { return }
        if Date() > deadline {
            stop()
            onStatus?(L("沒有認出臉孔，請用 Touch ID 或密碼解鎖"))
            return
        }
        // 多張臉：一律不解鎖
        guard faceCount == 1, let d = distance, d <= threshold else { hits = 0; return }
        hits += 1
        if hits >= 2 {
            stop()
            onMatch?()
        }
    }
}
