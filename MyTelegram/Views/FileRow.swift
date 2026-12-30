import SwiftUI
import TDLibKit

/// A13：檔案／音樂列。下載前顯示「↓」、下載中顯示進度圈、下載完顯示檔案圖示；點一下下載並用系統 App 開啟。
/// 例外：圖片檔顯示縮圖、點一下開 App 內檢視器；壓縮檔只下載，不自動開啟（開啟＝系統會直接解壓縮）
struct FileRow: View {
    @EnvironmentObject private var telegram: TelegramService
    let file: File
    let name: String
    /// SF Symbol；nil 時依副檔名決定
    let icon: String?
    let mimeType: String
    let outgoing: Bool
    /// 檔案的縮圖（文件才有）
    var thumbnail: Thumbnail? = nil
    var minithumbnail: Minithumbnail? = nil
    /// 圖片檔才有：點一下開圖片檢視器
    var onOpenImage: (() -> Void)? = nil

    private var isArchive: Bool {
        ["zip", "rar", "7z", "gz", "tgz", "tar", "bz2", "tbz", "xz", "txz", "zst", "lz", "lzma", "z", "cpio", "xip", "aar"]
            .contains((name as NSString).pathExtension.lowercased())
            || ["application/zip", "application/x-zip-compressed", "application/gzip", "application/x-tar",
                "application/x-7z-compressed", "application/vnd.rar", "application/x-rar-compressed"].contains(mimeType)
    }

    /// 圖片檔的縮圖：TDLib 給的縮圖 → 已下載的原檔縮小 → 內嵌的模糊小圖
    private var preview: NSImage? {
        guard onOpenImage != nil else { return nil }
        if let t = thumbnail, isDecodable(t.format), let path = telegram.localPath(for: t.file),
           let img = ImageCache.image(atPath: path) { return img }
        if let path = telegram.localPath(for: file),
           let img = ImageCache.thumbnail(atPath: path, maxPixel: 320) { return img }
        return ImageCache.image(minithumbnail: minithumbnail)
    }

    private var downloaded: Bool { telegram.localPath(for: file) != nil }
    private var progress: Double? { telegram.fileProgress[file.id] }
    private var downloading: Bool { telegram.openingFiles.contains(file.id) || progress != nil }

    private var symbol: String {
        if let icon { return icon }
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "zip", "rar", "7z", "gz", "tar": return "doc.zipper"
        case "xls", "xlsx", "csv", "numbers": return "tablecells.fill"
        case "doc", "docx", "pages", "txt", "md", "rtf": return "doc.text.fill"
        case "ppt", "pptx", "key": return "rectangle.on.rectangle.angled"
        case "mp3", "m4a", "wav", "flac", "aac", "ogg": return "music.note"
        case "mp4", "mov", "mkv", "avi", "webm": return "film.fill"
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return "photo.fill"
        case "apk", "ipa", "dmg", "pkg", "exe": return "shippingbox.fill"
        default: return "doc.fill"
        }
    }

    private var sizeText: String {
        let total = max(file.size, file.expectedSize)
        let fmt = ByteCountFormatter()
        fmt.countStyle = .file
        if let p = progress {
            let done = fmt.string(fromByteCount: Int64(Double(total) * p))
            return "\(Int(p * 100))% · \(done) / \(fmt.string(fromByteCount: total))"
        }
        return fmt.string(fromByteCount: total)
    }

    var body: some View {
        HStack(spacing: 10) {
            if let preview {
                Image(nsImage: preview).resizable().scaledToFill()
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        if downloading || !downloaded {
                            statusIcon.frame(width: 32, height: 32)
                                .background(Circle().fill(.black.opacity(0.45)))
                        }
                    }
            } else {
                statusIcon
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(outgoing ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(AccentTheme.current.color)))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.weight(.semibold)).lineLimit(2)
                Text(sizeText).font(.caption.monospacedDigit())
                    .foregroundStyle(outgoing ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 0)
        }
        .frame(minWidth: 200, maxWidth: 300, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: tapped)
        .help(hint)
        .onAppear {
            if onOpenImage != nil, let t = thumbnail, isDecodable(t.format) { telegram.download(t.file, priority: 16) }
        }
    }

    /// 下載箭頭／進度圈／檔案圖示
    @ViewBuilder
    private var statusIcon: some View {
        if downloading {
            if let progress {
                Circle()
                    .trim(from: 0, to: max(progress, 0.03))
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(6)
            } else {
                ProgressView().controlSize(.small).tint(.white)
            }
        } else {
            Image(systemName: downloaded ? symbol : "arrow.down")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private var hint: String {
        if onOpenImage != nil { return L("點一下開啟原圖") }
        if isArchive { return downloaded ? L("在 Finder 中顯示") : L("點一下下載") }
        return downloaded ? L("點一下開啟") : L("點一下下載並開啟")
    }

    private func tapped() {
        if let onOpenImage {
            onOpenImage()
        } else if !isArchive {
            telegram.open(file)
        } else if downloaded {
            telegram.revealInFinder(file)
        } else if !downloading {
            Task { _ = await telegram.fetch(file) }
        }
    }
}

extension String {
    /// 空字串回傳 nil，方便用 ?? 給預設值
    var nonEmpty: String? { isEmpty ? nil : self }
}
