import SwiftUI
import TDLibKit

/// 輸入框旁的表情面板：表情符號／貼圖／GIF 三個分頁（仿官方 App）
struct EmojiPanel: View {
    enum Tab: String, CaseIterable { case emoji, sticker, gif }

    @EnvironmentObject private var telegram: TelegramService
    /// 點表情符號：插入輸入框（面板不關）
    let onEmoji: (String) -> Void
    /// 點貼圖／GIF：直接送出（面板關閉）
    let onSticker: (Sticker) -> Void
    let onGif: (TDLibKit.Animation) -> Void

    @AppStorage("emojiPanel.tab") private var tab: Tab = .emoji

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .emoji: EmojiGrid(onPick: onEmoji)
                case .sticker: StickerBrowser(onPick: onSticker)
                case .gif: GifBrowser(onPick: onGif)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            Picker("", selection: $tab) {
                Text(L("表情符號")).tag(Tab.emoji)
                Text(L("貼圖")).tag(Tab.sticker)
                Text("GIF").tag(Tab.gif)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
        }
        .frame(width: 360, height: 440)
    }
}

// MARK: - 表情符號

private struct EmojiGrid: View {
    let onPick: (String) -> Void
    @AppStorage("emojiPanel.recent") private var recentRaw = ""

    private var recent: [String] { recentRaw.split(separator: "\u{1F}").map(String.init) }
    private let columns = Array(repeating: GridItem(.fixed(36), spacing: 4), count: 8)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                if !recent.isEmpty {
                    section(L("最近使用過"), recent)
                }
                ForEach(EmojiCatalog.categories, id: \.title) { c in
                    section(L(c.title), c.emojis)
                }
            }
            .padding(10)
        }
    }

    private func section(_ title: String, _ emojis: [String]) -> some View {
        Section {
            ForEach(Array(emojis.enumerated()), id: \.offset) { _, e in
                Button { pick(e) } label: {
                    Text(e).font(.system(size: 26)).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
                .background(.background)
        }
    }

    private func pick(_ e: String) {
        onPick(e)
        var list = recent.filter { $0 != e }
        list.insert(e, at: 0)
        recentRaw = list.prefix(24).joined(separator: "\u{1F}")
    }
}

/// 內建表情清單（依官方分類）
enum EmojiCatalog {
    struct Category { let title: String; let emojis: [String] }

    private static func split(_ s: String) -> [String] { s.map(String.init) }

    static let categories: [Category] = [
        Category(title: "表情與人物", emojis: split(
            "😀😃😄😁😆😅🤣😂🙂🙃😉😊😇🥰😍🤩😘😗😚😙😋😛😜🤪😝🤑🤗🤭🤫🤔🤐🤨😐😑😶😏😒🙄😬🤥😌😔😪🤤😴😷🤒🤕🤢🤮🥵🥶🥴😵🤯🤠🥳😎🤓🧐😕😟🙁😮😯😲😳🥺😦😧😨😰😥😢😭😱😖😣😞😓😩😫🥱😤😡😠🤬😈👿💀💩🤡👻👽🤖😺😸😹😻😼😽🙀😿😾"
        )),
        Category(title: "手勢與身體", emojis: split(
            "👋🤚🖐✋🖖👌🤌🤏✌🤞🤟🤘🤙👈👉👆🖕👇☝👍👎✊👊🤛🤜👏🙌👐🤲🤝🙏✍💅🤳💪🦾🦵🦶👂🦻👃🧠👀👁👅👄💋"
        )),
        Category(title: "愛心與符號", emojis: split(
            "❤🧡💛💚💙💜🖤🤍🤎💔❣💕💞💓💗💖💘💝💟☮✝☯🕉☸✡🔯☦🛐⛎♈♉♊♋♌♍♎♏♐♑♒♓🆗🆒🆕🆙🆓✅❌⭕❗❓‼⁉💯🔥✨⭐🌟💫💥💢💦💤🎵🎶➕➖➗✖♾💲"
        )),
        Category(title: "動物與自然", emojis: split(
            "🐶🐱🐭🐹🐰🦊🐻🐼🐨🐯🦁🐮🐷🐸🐵🙈🙉🙊🐔🐧🐦🐤🦆🦅🦉🦇🐺🐗🐴🦄🐝🐛🦋🐌🐞🐜🐢🐍🦎🐙🦑🦐🦀🐡🐠🐟🐬🐳🐋🦈🐊🐅🐆🦓🦍🐘🦛🦏🐪🐫🦒🦘🐃🐂🐄🐎🐖🐏🐑🦙🐐🦌🐕🐩🐈🐓🦃🦚🦜🦢🕊🐇🦝🦨🦡🦦🦥🐁🐀🐿🦔🌵🎄🌲🌳🌴🌱🌿☘🍀🎍🎋🍃🍂🍁🍄🌾💐🌷🌹🥀🌺🌸🌼🌻🌞🌝🌛🌜🌚🌕🌙🌎⭐⚡☄☀🌤⛅🌦🌧⛈🌩❄☃⛄🌬💨🌪🌈☔💧🌊"
        )),
        Category(title: "食物與飲料", emojis: split(
            "🍏🍎🍐🍊🍋🍌🍉🍇🍓🫐🍈🍒🍑🥭🍍🥥🥝🍅🍆🥑🥦🥬🥒🌶🌽🥕🧄🧅🥔🍠🥐🥯🍞🥖🥨🧀🥚🍳🧈🥞🧇🥓🥩🍗🍖🌭🍔🍟🍕🥪🥙🧆🌮🌯🥗🥘🍝🍜🍲🍛🍣🍱🥟🦪🍤🍙🍚🍘🍥🥠🥮🍢🍡🍧🍨🍦🥧🧁🍰🎂🍮🍭🍬🍫🍿🍩🍪🌰🥜🍯🥛🍼☕🍵🧃🥤🍶🍺🍻🥂🍷🥃🍸🍹🧉🍾🧊"
        )),
        Category(title: "活動與物品", emojis: split(
            "⚽🏀🏈⚾🥎🎾🏐🏉🥏🎱🏓🏸🏒🏑🥍🏏⛳🏹🎣🥊🥋🎽⛸🥌🛷🎿🏆🥇🥈🥉🏅🎖🎗🎫🎟🎪🎭🎨🎬🎤🎧🎼🎹🥁🎷🎺🎸🎻🎲♟🎯🎳🎮🕹🧩📱💻⌨🖥🖨🖱💾💿📷📸📹🎥📞☎📺📻⏰⌛💡🔦💵💴💶💷💰💳💎⚖🔧🔨⚒🛠⛏🔩⚙🔫💣🔪🛡🔮💊💉🧪🌡🧹🧺🧻🚽🛁🔑🗝🚪🛋🛏🎁🎈🎏🎀🎊🎉✉📩📨📧💌📦📝📁📂📅📆📌📍✂🖊🖋✒🖌🖍✏🔍🔎🔒🔓"
        )),
        Category(title: "旅行與地點", emojis: split(
            "🚗🚕🚙🚌🚎🏎🚓🚑🚒🚐🚚🚛🚜🛴🚲🛵🏍🚨🚔🚍🚘🚖🚡🚠🚟🚃🚋🚞🚝🚄🚅🚈🚂🚆🚇🚊🚉✈🛫🛬🛩💺🛰🚀🛸🚁🛶⛵🚤🛥🛳⛴🚢⚓⛽🚧🚦🚥🗺🗿🗽🗼🏰🏯🏟🎡🎢🎠⛲⛱🏖🏝🏜🌋⛰🏔🗻🏕⛺🏠🏡🏘🏚🏗🏭🏢🏬🏣🏤🏥🏦🏨🏪🏫🏩💒🏛⛪🕌🕍🛕🕋⛩🗾🎑🏞🌅🌄🌠🎇🎆🌇🌆🏙🌃🌌🌉🌁"
        )),
    ]
}

// MARK: - 貼圖

private struct StickerBrowser: View {
    @EnvironmentObject private var telegram: TelegramService
    let onPick: (Sticker) -> Void

    @State private var sets: [StickerSetInfo] = []
    @State private var recent: [Sticker] = []
    @State private var setStickers: [TdInt64: [Sticker]] = [:]
    @State private var loaded = false

    private let columns = Array(repeating: GridItem(.fixed(62), spacing: 6), count: 5)

    var body: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                // 上方：各貼圖組的封面，點了跳到該組
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if !recent.isEmpty {
                            Button { withAnimation { proxy.scrollTo("recent", anchor: .top) } } label: {
                                Image(systemName: "clock").font(.system(size: 18)).frame(width: 34, height: 34)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(sets, id: \.id) { s in
                            Button { withAnimation { proxy.scrollTo(s.id.rawValue, anchor: .top) } } label: {
                                if let cover = s.covers.first {
                                    StickerView(sticker: cover, maxSide: 30, animate: false).frame(width: 34, height: 34)
                                } else {
                                    Text(String(s.title.prefix(1))).frame(width: 34, height: 34)
                                }
                            }
                            .buttonStyle(.plain)
                            .help(s.title)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                }
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if !recent.isEmpty {
                            header(L("最近使用過")).id("recent")
                            grid(recent)
                        }
                        ForEach(sets, id: \.id) { s in
                            header(s.title).id(s.id.rawValue)
                            if let list = setStickers[s.id] {
                                grid(list)
                            } else {
                                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 62)
                                    .task { setStickers[s.id] = await telegram.stickers(inSet: s.id) }
                            }
                        }
                        if loaded, sets.isEmpty, recent.isEmpty {
                            Text(L("還沒有安裝任何貼圖")).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 200)
                        }
                    }
                    .padding(10)
                }
            }
        }
        .overlay { if !loaded { ProgressView() } }
        .task {
            async let s = telegram.installedStickerSets()
            async let r = telegram.recentStickers()
            sets = await s
            recent = Array(await r.prefix(20))
            loaded = true
        }
    }

    private func header(_ t: String) -> some View {
        Text(t.uppercased()).font(.caption.bold()).foregroundStyle(.secondary)
    }

    private func grid(_ list: [Sticker]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(list, id: \.id) { s in
                Button { onPick(s) } label: {
                    StickerView(sticker: s, maxSide: 58, animate: false).frame(width: 62, height: 62)
                }
                .buttonStyle(.plain)
                .help(s.emoji)
            }
        }
    }
}

// MARK: - GIF（收藏的）

private struct GifBrowser: View {
    @EnvironmentObject private var telegram: TelegramService
    let onPick: (TDLibKit.Animation) -> Void
    @State private var gifs: [TDLibKit.Animation] = []
    @State private var loaded = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(gifs, id: \.animation.id) { a in
                    Button { onPick(a) } label: { GifCell(animation: a) }
                        .buttonStyle(.plain)
                }
            }
            .padding(10)
            if loaded, gifs.isEmpty {
                Text(L("還沒有收藏任何 GIF")).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .overlay { if !loaded { ProgressView() } }
        .task {
            gifs = await telegram.savedGifs()
            loaded = true
        }
    }
}

private struct GifCell: View {
    @EnvironmentObject private var telegram: TelegramService
    let animation: TDLibKit.Animation

    private var thumbPath: String? {
        guard let t = animation.thumbnail else { return nil }
        switch t.format {
        case .thumbnailFormatJpeg, .thumbnailFormatPng, .thumbnailFormatWebp, .thumbnailFormatGif:
            return telegram.localPath(for: t.file)
        default: return nil
        }
    }

    var body: some View {
        ZStack {
            if let thumbPath, let img = ImageCache.image(atPath: thumbPath) {
                Image(nsImage: img).resizable().scaledToFill()
            } else if let img = ImageCache.image(minithumbnail: animation.minithumbnail) {
                Image(nsImage: img).resizable().scaledToFill().blur(radius: 4)
            } else {
                Color.secondary.opacity(0.15)
            }
        }
        .frame(height: 80)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onAppear { telegram.download(animation.thumbnail?.file, priority: 8) }
    }
}
