import AppKit
import Lottie
import SwiftUI

/// D2 動態貼圖：TGS（gzip 壓縮的 Lottie JSON）用 Lottie 播；WebM（VP9＋透明）用自己的解碼器播。
enum AnimatedStickerLoader {
    /// 解出 TGS 的 Lottie 動畫（快取，避免捲動時重複解壓）
    @MainActor private static var cache: [String: LottieAnimation] = [:]

    @MainActor
    static func lottie(path: String) -> LottieAnimation? {
        if let a = cache[path] { return a }
        guard let gz = FileManager.default.contents(atPath: path),
              let json = gunzip(gz),
              let a = try? LottieAnimation.from(data: json) else { return nil }
        if cache.count > 200 { cache.removeAll() }
        cache[path] = a
        return a
    }

    /// gzip → 原始資料：略過 gzip 標頭與結尾 8 bytes，中間是 raw deflate（Apple 的 .zlib 演算法就是 raw deflate）
    static func gunzip(_ data: Data) -> Data? {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1F, b[1] == 0x8B, b[2] == 8 else {
            // 不是 gzip：有些 tgs 其實是未壓縮的 JSON
            return b.first == UInt8(ascii: "{") ? data : nil
        }
        let flags = b[3]
        var i = 10
        if flags & 0x04 != 0 { // FEXTRA
            guard i + 2 <= b.count else { return nil }
            i += 2 + Int(b[i]) | Int(b[i + 1]) << 8
        }
        if flags & 0x08 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 } // FNAME
        if flags & 0x10 != 0 { while i < b.count && b[i] != 0 { i += 1 }; i += 1 } // FCOMMENT
        if flags & 0x02 != 0 { i += 2 } // FHCRC
        guard i < b.count - 8 else { return nil }
        let deflated = Data(b[i..<(b.count - 8)]) as NSData
        return try? deflated.decompressed(using: .zlib) as Data
    }
}

/// TGS 貼圖
struct LottieStickerView: View {
    let path: String

    var body: some View {
        if let anim = AnimatedStickerLoader.lottie(path: path) {
            LottieView(animation: anim)
                .playing(loopMode: .loop)
                .resizable()
        } else {
            Color.clear
        }
    }
}

/// WebM 影片貼圖：背景佇列逐格解碼，主執行緒把畫面放到 layer 上；移除時停止並釋放解碼器
struct WebMStickerView: NSViewRepresentable {
    let path: String

    func makeNSView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.start(path: path)
        return v
    }

    func updateNSView(_ v: PlayerView, context: Context) {}

    static func dismantleNSView(_ v: PlayerView, coordinator: ()) {
        v.stop()
    }

    final class PlayerView: NSView {
        private let queue = DispatchQueue(label: "mytg.webm-sticker", qos: .userInitiated)
        /// 每次 start/stop 都換代；舊的解碼迴圈看到代數不同就自己結束
        private var generation = 0

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.contentsGravity = .resizeAspect
        }

        required init?(coder: NSCoder) { fatalError() }

        func start(path: String) {
            generation += 1
            let gen = generation
            queue.async { [weak self] in
                guard let data = FileManager.default.contents(atPath: path),
                      let source = WebMFrameSource(data: data) else { return }
                self?.step(source, gen: gen)
            }
        }

        func stop() {
            generation += 1
            layer?.contents = nil
        }

        /// 在背景佇列解一格 → 回主執行緒顯示 → 依影格長度排下一格
        private func step(_ source: WebMFrameSource, gen: Int) {
            let started = DispatchTime.now()
            guard let (image, duration) = source.next() else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, gen == self.generation else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.layer?.contents = image
                CATransaction.commit()
                let spent = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1e9
                self.queue.asyncAfter(deadline: .now() + max(duration - spent, 0.005)) { [weak self] in
                    guard let self else { return }
                    // 讀代數要回主執行緒；這裡直接用捕捉的 gen 比對最新值
                    DispatchQueue.main.async {
                        guard gen == self.generation else { return }
                        self.queue.async { self.step(source, gen: gen) }
                    }
                }
            }
        }
    }
}
