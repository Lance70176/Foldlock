import SwiftUI
import TDLibKit

/// A13：檔案／音樂列。下載前顯示「↓」、下載中顯示進度圈、下載完顯示檔案圖示；點一下下載並用系統 App 開啟
struct FileRow: View {
    @EnvironmentObject private var telegram: TelegramService
    let file: File
    let name: String
    /// SF Symbol；nil 時依副檔名決定
    let icon: String?
    let mimeType: String
    let outgoing: Bool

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
            ZStack {
                Circle().fill(outgoing ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(AccentTheme.current.color))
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
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.weight(.semibold)).lineLimit(2)
                Text(sizeText).font(.caption.monospacedDigit())
                    .foregroundStyle(outgoing ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
            }
            Spacer(minLength: 0)
        }
        .frame(minWidth: 200, maxWidth: 300, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { telegram.open(file) }
        .help(downloaded ? L("點一下開啟") : L("點一下下載並開啟"))
    }
}

extension String {
    /// 空字串回傳 nil，方便用 ?? 給預設值
    var nonEmpty: String? { isEmpty ? nil : self }
}
