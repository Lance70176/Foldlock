import AppKit
import SwiftUI
import TDLibKit

/// 記憶體圖片快取：列表捲動時不必每次重新從磁碟解碼
enum ImageCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
        return c
    }()

    static func image(atPath path: String) -> NSImage? {
        if let hit = cache.object(forKey: path as NSString) { return hit }
        guard let img = NSImage(contentsOfFile: path) else { return nil }
        cache.setObject(img, forKey: path as NSString)
        return img
    }

    static func image(minithumbnail: Minithumbnail?) -> NSImage? {
        guard let m = minithumbnail else { return nil }
        return NSImage(data: m.data)
    }
}

/// 圓形頭像：有照片就顯示照片（需要時自動下載），沒有就顯示彩色字母
struct Avatar: View {
    @EnvironmentObject private var telegram: TelegramService
    let title: String
    let id: Int64
    var photo: File? = nil
    var minithumbnail: Minithumbnail? = nil
    var size: CGFloat = 40

    private static let palette: [Color] = [.red, .orange, .green, .teal, .blue, .indigo, .purple, .pink]

    var body: some View {
        Group {
            if let path = telegram.localPath(for: photo), let img = ImageCache.image(atPath: path) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let img = ImageCache.image(minithumbnail: minithumbnail) {
                Image(nsImage: img).resizable().scaledToFill().blur(radius: 2)
            } else {
                Circle()
                    .fill(Self.palette[Int(UInt64(bitPattern: id) % UInt64(Self.palette.count))].gradient)
                    .overlay(
                        Text(String(title.first ?? "?"))
                            .font(.system(size: size * 0.42, weight: .semibold))
                            .foregroundStyle(.white)
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .onAppear { telegram.download(photo, priority: 1) }
        .onChange(of: photo?.id) { _, _ in telegram.download(photo, priority: 1) }
    }
}

/// macOS 的 NSImage 能直接解碼的縮圖格式（mpeg4 / tgs / webm 不行，改用 minithumbnail）
private func isDecodable(_ format: ThumbnailFormat) -> Bool {
    switch format {
    case .thumbnailFormatJpeg, .thumbnailFormatPng, .thumbnailFormatWebp, .thumbnailFormatGif: return true
    default: return false
    }
}

/// 依原始尺寸等比縮進 maxW × maxH（不放大）
private func fit(width: Int, height: Int, maxW: CGFloat, maxH: CGFloat) -> CGSize {
    let w = CGFloat(max(width, 1)), h = CGFloat(max(height, 1))
    let scale = min(maxW / w, maxH / h, 1)
    return CGSize(width: max(80, (w * scale).rounded()), height: max(60, (h * scale).rounded()))
}

/// 影片／GIF／圓形影片的縮圖：顯示縮圖＋播放鍵或 GIF 標籤＋長度；點一下下載並用系統播放器開啟
struct VideoThumbView: View {
    enum Kind { case video(duration: Int), gif, round(duration: Int) }

    @EnvironmentObject private var telegram: TelegramService
    let kind: Kind
    let thumbnail: Thumbnail?
    let minithumbnail: Minithumbnail?
    let file: File
    let width: Int
    let height: Int

    private var isRound: Bool { if case .round = kind { return true } else { return false } }

    private var displaySize: CGSize {
        isRound ? CGSize(width: 200, height: 200)
            : fit(width: width, height: height, maxW: 320, maxH: 360)
    }

    private var thumbPath: String? {
        guard let t = thumbnail, isDecodable(t.format) else { return nil }
        return telegram.localPath(for: t.file)
    }

    private var downloading: Bool { telegram.openingFiles.contains(file.id) }

    var body: some View {
        ZStack {
            if let thumbPath, let img = ImageCache.image(atPath: thumbPath) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let img = ImageCache.image(minithumbnail: minithumbnail) {
                Image(nsImage: img).resizable().scaledToFill().blur(radius: 6)
            } else {
                Color.black.opacity(0.6)
            }

            // 中央：播放鍵 / 下載中
            Group {
                if downloading {
                    ProgressView().controlSize(.regular).tint(.white)
                } else if case .gif = kind {
                    EmptyView()
                } else {
                    Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white)
                }
            }
            .frame(width: 52, height: 52)
            .background(Circle().fill(.black.opacity(downloadingOrPlayable ? 0.45 : 0)))

            // 左上角：長度或 GIF 標籤
            VStack {
                HStack {
                    Text(label)
                        .font(.caption2.monospacedDigit().bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.5)))
                    Spacer()
                }
                Spacer()
            }
            .padding(8)
            .opacity(isRound ? 0 : 1)
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .clipShape(isRound ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10)))
        .contentShape(Rectangle())
        .onTapGesture { telegram.open(file) }
        .help(downloading ? L("下載中…") : L("點一下播放"))
        .onAppear {
            if let t = thumbnail, isDecodable(t.format) { telegram.download(t.file, priority: 16) }
        }
    }

    private var downloadingOrPlayable: Bool {
        if downloading { return true }
        if case .gif = kind { return false }
        return true
    }

    private var label: String {
        switch kind {
        case .gif: return "GIF"
        case .video(let d), .round(let d): return String(format: "%d:%02d", d / 60, d % 60)
        }
    }
}

/// 貼圖：靜態 webp 直接顯示原圖；動態貼圖（tgs/webm）macOS 無法直接播，顯示它的縮圖；都沒有就顯示 emoji
struct StickerView: View {
    @EnvironmentObject private var telegram: TelegramService
    let sticker: Sticker
    var maxSide: CGFloat = 160

    private var size: CGSize {
        let w = CGFloat(max(sticker.width, 1)), h = CGFloat(max(sticker.height, 1))
        let scale = maxSide / max(w, h)
        return CGSize(width: w * scale, height: h * scale)
    }

    /// 要顯示的檔案：webp 貼圖用本體，否則用可解碼的縮圖
    private var displayFile: File? {
        if case .stickerFormatWebp = sticker.format { return sticker.sticker }
        if let t = sticker.thumbnail, isDecodable(t.format) { return t.file }
        return nil
    }

    var body: some View {
        Group {
            if let path = telegram.localPath(for: displayFile), let img = ImageCache.image(atPath: path) {
                Image(nsImage: img).resizable().scaledToFit()
            } else {
                Text(sticker.emoji.isEmpty ? "🖼" : sticker.emoji)
                    .font(.system(size: maxSide * 0.55))
                    .opacity(displayFile == nil ? 1 : 0.35)
            }
        }
        .frame(width: size.width, height: size.height)
        .onAppear { telegram.download(displayFile, priority: 16) }
        .help(sticker.emoji)
    }
}

/// 訊息中的照片：先顯示模糊縮圖，下載完成後換成清晰圖；點一下用「預覽程式」開大圖
struct PhotoView: View {
    @EnvironmentObject private var telegram: TelegramService
    let photo: Photo
    var maxWidth: CGFloat = 320
    var maxHeight: CGFloat = 360

    /// 選夠清楚又不過大的尺寸：最長邊 ≥ 640 的最小一張，否則用最大那張
    private var size: PhotoSize? {
        let sorted = photo.sizes.sorted { $0.width * $0.height < $1.width * $1.height }
        return sorted.first { max($0.width, $0.height) >= 640 } ?? sorted.last
    }

    /// 依原圖比例縮進 maxWidth × maxHeight
    private var displaySize: CGSize {
        let w = CGFloat(size?.width ?? photo.minithumbnail?.width ?? 4)
        let h = CGFloat(size?.height ?? photo.minithumbnail?.height ?? 3)
        guard w > 0, h > 0 else { return CGSize(width: maxWidth, height: maxWidth * 0.75) }
        let scale = min(maxWidth / w, maxHeight / h, 1) // 等比縮小，不放大小圖
        return CGSize(width: max(80, (w * scale).rounded()), height: max(60, (h * scale).rounded()))
    }

    private var path: String? { telegram.localPath(for: size?.photo) }

    var body: some View {
        ZStack {
            if let path, let img = ImageCache.image(atPath: path) {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                if let thumb = ImageCache.image(minithumbnail: photo.minithumbnail) {
                    Image(nsImage: thumb).resizable().scaledToFill().blur(radius: 8)
                } else {
                    Color.secondary.opacity(0.15)
                }
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: displaySize.width, height: displaySize.height)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .onTapGesture {
            if let path { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
        }
        .help(path == nil ? L("下載中…") : L("點一下開啟原圖"))
        .onAppear { telegram.download(size?.photo, priority: 16) }
    }
}
