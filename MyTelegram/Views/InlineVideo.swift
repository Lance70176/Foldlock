import AppKit
import AVFoundation
import SwiftUI

/// D1 自動播放設定
enum Autoplay {
    static let gifKey = "autoplay.gif"
    static let videoKey = "autoplay.video"
    static let stickerKey = "autoplay.sticker"
    /// 影片超過這個大小就不自動下載播放（避免默默吃流量與硬碟）
    static let maxVideoBytes: Int64 = 15 * 1024 * 1024
}

/// 泡泡內靜音循環播放的影片（GIF 轉成的 mp4、短影片、圓形影片）。
/// 只在畫面上看得到時才建立；被移除時釋放播放器。
struct InlineVideoPlayer: NSViewRepresentable {
    let path: String

    func makeNSView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.load(path: path)
        return v
    }

    func updateNSView(_ v: PlayerView, context: Context) {
        if v.path != path { v.load(path: path) }
    }

    static func dismantleNSView(_ v: PlayerView, coordinator: ()) {
        v.unload()
    }

    final class PlayerView: NSView {
        private(set) var path = ""
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?
        private let playerLayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            playerLayer.videoGravity = .resizeAspectFill
            layer?.addSublayer(playerLayer)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }

        func load(path: String) {
            unload()
            self.path = path
            // TDLib 存的檔案有時沒有副檔名 → 明確告訴 AVFoundation 這是 mp4
            let url = URL(fileURLWithPath: path)
            let asset = AVURLAsset(url: url, options: url.pathExtension.isEmpty
                                   ? [AVURLAssetOverrideMIMETypeKey: "video/mp4"] : nil)
            let item = AVPlayerItem(asset: asset)
            let p = AVQueuePlayer()
            p.isMuted = true
            p.preventsDisplaySleepDuringVideoPlayback = false
            looper = AVPlayerLooper(player: p, templateItem: item)
            player = p
            playerLayer.player = p
            p.play()
        }

        func unload() {
            player?.pause()
            looper?.disableLooping()
            looper = nil
            player?.removeAllItems()
            player = nil
            playerLayer.player = nil
        }
    }
}

/// 真正的 .gif 檔（少數 GIF 沒被 Telegram 轉成 mp4）：用 NSImageView 播動畫
struct AnimatedImageView: NSViewRepresentable {
    let path: String

    func makeNSView(context: Context) -> NSImageView {
        let v = NSImageView()
        v.animates = true
        v.imageScaling = .scaleAxesIndependently
        v.canDrawSubviewsIntoLayer = true
        v.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        v.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        v.image = NSImage(contentsOfFile: path)
        return v
    }

    func updateNSView(_ v: NSImageView, context: Context) {}

    static func dismantleNSView(_ v: NSImageView, coordinator: ()) {
        v.animates = false
        v.image = nil
    }
}
