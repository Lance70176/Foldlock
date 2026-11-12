import AVFoundation
import SwiftUI
import Vision

/// 鏡頭即時畫面（鏡像，像照鏡子）
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        v.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.connection?.automaticallyAdjustsVideoMirroring = false
        layer.connection?.isVideoMirrored = true
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        v.layer = layer
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {}
}

/// 登錄與測試臉部解鎖
@MainActor
final class FaceEnrollModel: ObservableObject {
    static let samplesNeeded = 6

    let camera = FaceCamera()
    @Published var enrolling = false
    @Published var collected = 0
    @Published var faceCount = 0
    /// 測試：目前畫面跟登錄資料的距離
    @Published var liveDistance: Float?
    @Published var message: String?

    private var prints: [VNFeaturePrintObservation] = []
    private var templates: [VNFeaturePrintObservation] = FaceTemplateStore.load()
    private var lastSample = Date.distantPast

    func start() async {
        if CameraGuard.permission == .notDetermined { _ = await CameraGuard.requestPermission() }
        guard CameraGuard.permission == .granted else {
            message = L("需要攝影機權限才能使用臉部解鎖")
            return
        }
        camera.interval = 0.25
        camera.onFrame = { [weak self] pixels in
            let r = FacePrint.analyze(pixels)
            Task { @MainActor in self?.handle(r) }
        }
        camera.start()
    }

    func stop() {
        camera.onFrame = nil
        camera.stop()
    }

    func beginEnrollment() {
        prints = []
        collected = 0
        message = nil
        enrolling = true
    }

    private func handle(_ r: FacePrint.Result) {
        faceCount = r.faceCount
        guard let p = r.print else { liveDistance = nil; return }
        if enrolling {
            // 每 0.5 秒收一張，讓樣本有一點角度、表情變化
            guard Date().timeIntervalSince(lastSample) >= 0.5 else { return }
            lastSample = Date()
            prints.append(p)
            collected = prints.count
            if prints.count >= Self.samplesNeeded { finish() }
        } else if !templates.isEmpty {
            liveDistance = FacePrint.nearest(p, in: templates)
        }
    }

    private func finish() {
        enrolling = false
        // 基準 = 樣本兩兩之間的平均距離（同一個人的正常變化幅度）
        var sum: Float = 0, n: Float = 0
        for i in prints.indices {
            for j in prints.indices where j > i {
                if let d = FacePrint.distance(prints[i], prints[j]) { sum += d; n += 1 }
            }
        }
        let baseline = n > 0 ? max(sum / n, 0.01) : 0
        do {
            try FaceTemplateStore.save(prints, baseline: baseline)
            templates = prints
            message = L("登錄完成。可以看著鏡頭測試，再請別人或拿照片試試看是否會被誤認。")
        } catch {
            message = L("儲存失敗：%@", error.localizedDescription)
        }
    }
}

struct FaceEnrollView: View {
    @EnvironmentObject private var lock: AppLockManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = FaceEnrollModel()

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(L("臉部解鎖")).font(.headline)
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            CameraPreview(session: model.camera.session)
                .frame(width: 320, height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))

            Group {
                if model.enrolling {
                    ProgressView(value: Double(model.collected), total: Double(FaceEnrollModel.samplesNeeded))
                    Text(model.faceCount == 1 ? L("請看著鏡頭，稍微轉一下頭…")
                         : model.faceCount == 0 ? L("沒有看到臉，請靠近一點") : L("畫面裡只能有你一個人"))
                } else if lock.faceEnrolled || model.liveDistance != nil {
                    testReadout
                } else {
                    Text(L("在光線充足的地方，正對鏡頭，只讓你一個人入鏡。"))
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)

            if let m = model.message {
                Text(m).font(.callout).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }

            Button(lock.faceEnrolled ? L("重新登錄") : L("開始登錄")) { model.beginEnrollment() }
                .buttonStyle(.borderedProminent)
                .disabled(model.enrolling)
        }
        .padding(24)
        .frame(width: 400)
        .task {
            lock.enrollingFace = true
            await model.start()
        }
        .onDisappear {
            model.stop()
            lock.enrollingFace = false
            lock.refreshFaceEnrollment()
        }
        .onChange(of: model.enrolling) { _, now in if !now { lock.refreshFaceEnrollment() } }
    }

    /// 測試：距離越小越像；低於門檻＝會解鎖
    @ViewBuilder
    private var testReadout: some View {
        if let d = model.liveDistance {
            let ok = d <= lock.faceThreshold
            HStack(spacing: 8) {
                Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(ok ? .green : .red)
                Text(ok ? L("符合，會解鎖") : L("不符合"))
                Text(String(format: L("距離 %.2f／門檻 %.2f"), d, lock.faceThreshold)).monospacedDigit()
            }
        } else {
            Text(model.faceCount > 1 ? L("畫面裡有多張臉，不會解鎖") : L("看著鏡頭測試辨識"))
        }
    }
}
