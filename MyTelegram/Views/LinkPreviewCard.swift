import AppKit
import SwiftUI
import TDLibKit

/// A11 連結預覽卡片：左邊色條＋網站名稱／標題／摘要；有圖時小圖放右邊，大圖放下方。
/// 點卡片用瀏覽器（或 App 內）打開連結。
struct LinkPreviewCard: View {
    let preview: LinkPreview
    let outgoing: Bool
    @AppStorage(ChatFontSize.key) private var fontSize = ChatFontSize.default
    @Environment(\.openURL) private var openURL

    private var accent: AnyShapeStyle { outgoing ? AnyShapeStyle(.white) : AnyShapeStyle(.tint) }
    private var primary: AnyShapeStyle { outgoing ? AnyShapeStyle(.white) : AnyShapeStyle(.primary) }
    private var secondary: AnyShapeStyle { outgoing ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary) }

    /// 預覽附帶的圖片（文章封面、照片、影片封面、App 圖示…）
    private var photo: Photo? {
        switch preview.type {
        case .linkPreviewTypeArticle(let a): return a.photo
        case .linkPreviewTypePhoto(let p): return p.photo
        case .linkPreviewTypeVideo(let v): return v.cover
        case .linkPreviewTypeEmbeddedVideoPlayer(let v): return v.thumbnail
        case .linkPreviewTypeEmbeddedAnimationPlayer(let a): return a.thumbnail
        case .linkPreviewTypeEmbeddedAudioPlayer(let a): return a.thumbnail
        case .linkPreviewTypeApp(let a): return a.photo
        case .linkPreviewTypeWebApp(let w): return w.photo
        default: return nil
        }
    }

    private var isVideo: Bool {
        switch preview.type {
        case .linkPreviewTypeVideo, .linkPreviewTypeEmbeddedVideoPlayer, .linkPreviewTypeExternalVideo,
             .linkPreviewTypeEmbeddedAnimationPlayer, .linkPreviewTypeAnimation:
            return true
        default: return false
        }
    }

    /// 大圖：發送者選了「大圖」，或只有圖片沒有文字可顯示
    private var largeMedia: Bool {
        guard photo != nil else { return false }
        if preview.showLargeMedia { return true }
        return preview.title.isEmpty && preview.description.text.isEmpty
    }

    private var siteName: String {
        preview.siteName.isEmpty ? preview.displayUrl : preview.siteName
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5).fill(accent).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                if largeMedia && preview.showMediaAboveDescription { largeImage }
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        if !siteName.isEmpty {
                            Text(siteName).font(.system(size: fontSize - 1, weight: .semibold))
                                .foregroundStyle(accent).lineLimit(1)
                        }
                        if !preview.title.isEmpty {
                            Text(preview.title).font(.system(size: fontSize - 1, weight: .semibold))
                                .foregroundStyle(primary).lineLimit(2)
                        }
                        if !preview.description.text.isEmpty {
                            Text(RichText.attributed(preview.description, outgoing: outgoing))
                                .font(.system(size: fontSize - 2))
                                .foregroundStyle(secondary)
                                .lineLimit(5)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !largeMedia, let photo {
                        LinkThumb(photo: photo, side: 56, isVideo: isVideo)
                    }
                }
                if largeMedia && !preview.showMediaAboveDescription { largeImage }
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 6)
        .frame(maxWidth: 380, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(outgoing ? AnyShapeStyle(.white.opacity(0.15)) : AnyShapeStyle(.tint.opacity(0.08)))
        )
        .contentShape(Rectangle())
        .onTapGesture { open() }
        .help(preview.url)
    }

    @ViewBuilder
    private var largeImage: some View {
        if let photo {
            ZStack {
                PhotoView(photo: photo, maxWidth: 340, maxHeight: 240, onOpen: open)
                if isVideo { PlayBadge(size: 40) }
            }
        }
    }

    private func open() {
        if let url = URL(string: preview.url) { openURL(url) }
    }
}

/// 預覽卡右邊的小方圖
private struct LinkThumb: View {
    @EnvironmentObject private var telegram: TelegramService
    let photo: Photo
    let side: CGFloat
    let isVideo: Bool

    /// 夠清楚的最小尺寸（Retina 要兩倍）
    private var file: File? {
        let sorted = photo.sizes.sorted { $0.width * $0.height < $1.width * $1.height }
        return (sorted.first { min($0.width, $0.height) >= Int(side * 2) } ?? sorted.last)?.photo
    }

    var body: some View {
        ZStack {
            if let path = telegram.localPath(for: file), let img = ImageCache.image(atPath: path) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let thumb = ImageCache.image(minithumbnail: photo.minithumbnail) {
                Image(nsImage: thumb).resizable().scaledToFill().blur(radius: 4)
            } else {
                Color.secondary.opacity(0.15)
            }
            if isVideo { PlayBadge(size: 22) }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .onAppear { telegram.download(file, priority: 12) }
    }
}

private struct PlayBadge: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: size * 0.42))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(.black.opacity(0.45)))
            .allowsHitTesting(false)
    }
}
