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
        .help(path == nil ? "下載中…" : "點一下開啟原圖")
        .onAppear { telegram.download(size?.photo, priority: 16) }
    }
}
