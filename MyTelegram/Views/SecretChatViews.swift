import SwiftUI
import TDLibKit

/// D4：加密金鑰（跟對方手機上「加密金鑰」畫面比對：圖案與數字一樣，代表沒有被中間人攔截）
struct EncryptionKeyView: View {
    @Environment(\.dismiss) private var dismiss
    let keyHash: Data
    let peerName: String

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text(L("加密金鑰")).font(.headline)
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            KeyIdenticon(keyHash: keyHash)
                .frame(width: 200, height: 200)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            Text(Self.hex(keyHash))
                .font(.system(size: 13, design: .monospaced))
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Text(L("如果這張圖和數字跟 %@ 手機上「加密金鑰」顯示的一樣，你們的秘密聊天就是安全的端對端加密。", peerName))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 380)
    }

    /// 十六進位（與官方 App 相同排法）：前 32 bytes，每行 8 bytes、每 4 bytes 多空一格
    static func hex(_ d: Data) -> String {
        let bytes = [UInt8](d.prefix(32))
        var lines: [String] = []
        for row in stride(from: 0, to: bytes.count, by: 8) {
            let line = bytes[row..<min(row + 8, bytes.count)].map { String(format: "%02x", $0) }
            let left = line.prefix(4).joined(separator: " ")
            let right = line.dropFirst(4).joined(separator: " ")
            lines.append(right.isEmpty ? left : left + "   " + right)
        }
        return lines.joined(separator: "\n")
    }
}

/// 四色方格（與官方 App 的畫法相同）：每格 2 bit。
/// 新版秘密聊天的雜湊是 36 bytes → 12×12；舊版 16 bytes → 8×8
struct KeyIdenticon: View {
    let keyHash: Data

    private static let colors: [Color] = [
        Color(red: 1, green: 1, blue: 1),
        Color(red: 0xD5 / 255, green: 0xE6 / 255, blue: 0xF3 / 255),
        Color(red: 0x2D / 255, green: 0x57 / 255, blue: 0x75 / 255),
        Color(red: 0x2F / 255, green: 0x99 / 255, blue: 0xC9 / 255),
    ]

    var body: some View {
        Canvas { ctx, size in
            let b = [UInt8](keyHash)
            guard b.count >= 16 else { return }
            let n = b.count >= 36 ? 12 : 8
            let cell = size.width / CGFloat(n)
            var bit = 0
            for y in 0..<n {
                for x in 0..<n {
                    let v = Int(b[bit / 8] >> UInt8(bit % 8)) & 3
                    bit += 2
                    let r = CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)
                    ctx.fill(Path(r), with: .color(Self.colors[v]))
                }
            }
        }
    }
}

/// 秘密聊天狀態列：等待對方上線、已結束
struct SecretChatStatusBar: View {
    let state: SecretChatState
    let peerName: String

    var body: some View {
        switch state {
        case .secretChatStatePending:
            bar(L("正在等待 %@ 上線，對方上線後就會完成加密設定…", peerName), icon: "hourglass")
        case .secretChatStateClosed:
            bar(L("這個秘密聊天已經結束。"), icon: "lock.slash")
        case .secretChatStateReady:
            EmptyView()
        }
    }

    private func bar(_ text: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(text).lineLimit(2)
            Spacer()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}
