import SwiftUI
import TDLibKit

struct MainView: View {
    @EnvironmentObject private var telegram: TelegramService
    @EnvironmentObject private var accounts: AccountManager
    @State private var confirmLogout = false
    @FocusState private var searchFocused: Bool
    @State private var selection: Int64?
    /// 聊天標題列 → ChatView 的傳話筒
    @StateObject private var chatToolbar = ChatToolbarBridge()
    /// 正在按住的聊天列（按下就切換用）、按下時它是不是本來就選取了
    @State private var pressingChat: Int64?
    @State private var pressedWasSelected = false
    @AppStorage(UIScale.key) private var ui = UIScale.default
    @State private var search = ""
    /// 目前看的列表：全部、某個資料夾、或封存
    @State private var list: ChatListKey = .main
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    /// 帳號選單從這個 NSView 上方彈出
    @State private var menuAnchor: NSView?

    // A14：全域訊息搜尋結果
    @State private var messageResults: [Message] = []
    @State private var searchTask: Task<Void, Never>?

    // B1：預覽、清除紀錄、刪除／退出的確認
    @State private var previewing: ChatItem?
    @State private var confirmClear: ChatItem?
    @State private var confirmLeave: ChatItem?
    /// 新增／編輯資料夾
    @State private var editingFolder: FolderEditTarget?
    @State private var confirmDeleteFolder: ChatFolderInfo?
    /// 新增群組／秘密聊天／頻道
    @State private var creating: NewChatKind?
    /// 我的資料（帳號選單 →「我的資料…」）
    @State private var editingProfile = false
    /// 底部分頁：聯絡人／聊天
    @State private var tab: SidebarTab = .chats

    private var visibleChats: [ChatItem] {
        // 搜尋時一律從「全部」找，比較符合直覺
        let source = telegram.sortedChats(in: search.isEmpty ? list : .main)
        guard !search.isEmpty else { return source }
        return source.filter {
            $0.title.localizedCaseInsensitiveContains(search)
                || (telegram.isSavedMessages($0.id) && L("儲存的訊息").localizedCaseInsensitiveContains(search))
        }
    }

    private var archivedCount: Int { telegram.sortedChats(in: .archive).count }

    private func consumePendingOpen() {
        guard let id = telegram.pendingOpenChat else { return }
        telegram.pendingOpenChat = nil
        // 列表可能還在載入：交給既有的 openChat 流程（會切到正確的列表）
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .openChat, object: nil, userInfo: ["chatId": id])
        }
    }

    var body: some View {
        NavigationSplitView {
            HStack(spacing: 0) {
                if !telegram.folders.isEmpty {
                    FolderRail(
                        selection: $list,
                        onNew: { editingFolder = FolderEditTarget(folderId: nil) },
                        onEdit: { editingFolder = FolderEditTarget(folderId: $0) },
                        onDelete: { id in confirmDeleteFolder = telegram.folders.first { $0.id == id } }
                    )
                    Divider()
                }
                chatList
            }
            // 左右分界：側欄淡灰底（延伸到標題列，最上方不透出桌面）＋右側一條分隔線
            .background(Color.sidebarSurface.ignoresSafeArea())
            .overlay(alignment: .trailing) {
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
            }
            .navigationSplitViewColumnWidth(min: 340, ideal: 390 * ui)
        } detail: {
            if let id = selection, let chat = telegram.chats[id] {
                // 標題列掛在 .id(id) 外面：切換聊天時沿用同一組工具列，只更新內容
                ChatView(chat: chat, toolbarBridge: chatToolbar).id(id)
                    .modifier(ChatToolbar(chat: chat, bridge: chatToolbar))
            } else {
                Text(L("選擇一個聊天開始傳訊息"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 點系統通知、點 @提及 → 切到那個聊天
        .onReceive(NotificationCenter.default.publisher(for: .openChat)) { note in
            guard let id = note.userInfo?["chatId"] as? Int64 else { return }
            if let mid = note.userInfo?["messageId"] as? Int64 { telegram.pendingJump[id] = mid }
            search = ""
            if let chat = telegram.chats[id], chat.positions[list] == nil {
                list = chat.positions[.archive] != nil ? .archive : .main
            }
            selection = id
        }
        .onChange(of: list) { _, new in
            Task { await telegram.loadAllChats(in: new) }
        }
        // D3：點別的帳號的通知 → 切帳號後在這裡打開聊天
        .onAppear {
            consumePendingOpen()
            #if DEBUG
            if DemoData.isOn { selection = DemoData.openChatId; DemoData.captureAndQuit() }
            #endif
        }
        .onChange(of: telegram.pendingOpenChat) { _, _ in consumePendingOpen() }
        .confirmationDialog(L("登出「%@」？", accounts.displayName(accounts.activeId)),
                            isPresented: $confirmLogout, titleVisibility: .visible) {
            Button(L("登出"), role: .destructive) { Task { await telegram.logOut() } }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("只會登出這台 Mac 上的這個帳號，並刪除它的本機資料；手機和其他裝置不受影響。"))
        }
        .onChange(of: search) { _, q in runGlobalSearch(q) }
        .sheet(item: $editingFolder) { target in
            FolderEditor(target: target)
        }
        .sheet(isPresented: $editingProfile) {
            MyProfileView()
        }
        .sheet(item: $creating) { kind in
            NewChatSheet(kind: kind)
        }
        .confirmationDialog(
            L("刪除資料夾「%@」？", confirmDeleteFolder?.name.text.text ?? ""),
            isPresented: Binding(get: { confirmDeleteFolder != nil }, set: { if !$0 { confirmDeleteFolder = nil } }),
            titleVisibility: .visible
        ) {
            if let f = confirmDeleteFolder {
                Button(L("刪除"), role: .destructive) {
                    if list == .folder(f.id) { list = .main }
                    Task { await telegram.deleteFolder(f.id) }
                }
            }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("聊天本身不會被刪除。"))
        }
        .sheet(item: $previewing) { chat in
            ChatPreview(chat: chat) { selection = chat.id }
        }
        .confirmationDialog(
            L("清除「%@」的聊天紀錄？", confirmClear?.title ?? ""),
            isPresented: Binding(get: { confirmClear != nil }, set: { if !$0 { confirmClear = nil } }),
            titleVisibility: .visible
        ) {
            if let c = confirmClear {
                if !telegram.isGroupOrChannel(c), c.canBeDeletedForAllUsers {
                    Button(L("也為對方清除"), role: .destructive) { Task { await telegram.clearHistory(c.id, revoke: true) } }
                }
                Button(L("清除"), role: .destructive) { Task { await telegram.clearHistory(c.id, revoke: false) } }
            }
            Button(L("取消"), role: .cancel) {}
        }
        .confirmationDialog(
            confirmLeave.map { leaveTitle($0) } ?? "",
            isPresented: Binding(get: { confirmLeave != nil }, set: { if !$0 { confirmLeave = nil } }),
            titleVisibility: .visible
        ) {
            if let c = confirmLeave {
                if !telegram.isGroupOrChannel(c), c.canBeDeletedForAllUsers {
                    Button(L("也為對方刪除"), role: .destructive) { leave(c, revoke: true) }
                }
                Button(leaveButton(c), role: .destructive) { leave(c, revoke: false) }
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    // MARK: - B1 聊天右鍵選單

    @ViewBuilder
    private func chatMenu(_ chat: ChatItem) -> some View {
        let currentList = search.isEmpty ? list : .main
        let pinned = chat.positions[currentList]?.isPinned ?? false
        let muted = telegram.isMuted(chat)
        let unread = chat.unreadCount > 0 || chat.isMarkedAsUnread
        let archived = chat.positions[.archive] != nil

        Button { openWindow(value: ChatWindowTarget(account: telegram.accountId, chatId: chat.id)) } label: {
            Label(L("在新視窗中開啟"), systemImage: "macwindow.badge.plus")
        }
        Button { Task { await telegram.setChatPinned(chat.id, in: currentList, pinned: !pinned) } } label: {
            Label(pinned ? L("取消置頂") : L("置頂"), systemImage: pinned ? "pin.slash" : "pin")
        }
        if muted {
            Button { Task { await telegram.setMute(chat.id, seconds: 0) } } label: {
                Label(L("開啟通知"), systemImage: "bell")
            }
        } else {
            Menu {
                Button(L("1 小時")) { Task { await telegram.setMute(chat.id, seconds: 3600) } }
                Button(L("8 小時")) { Task { await telegram.setMute(chat.id, seconds: 8 * 3600) } }
                Button(L("2 天")) { Task { await telegram.setMute(chat.id, seconds: 2 * 86400) } }
                Button(L("永久")) { Task { await telegram.setMute(chat.id, seconds: Int(Int32.max)) } }
            } label: {
                Label(L("關閉通知"), systemImage: "bell.slash")
            }
        }
        Button {
            Task { unread ? await telegram.markChatRead(chat.id) : await telegram.markChatUnread(chat.id) }
        } label: {
            Label(unread ? L("標示為已讀") : L("標示為未讀"),
                  systemImage: unread ? "checkmark.message" : "message.badge")
        }
        Button { previewing = chat } label: {
            Label(L("預覽"), systemImage: "eye")
        }
        if !telegram.isSavedMessages(chat.id) {
            Button { Task { await telegram.setArchived(chat.id, archived: !archived) } } label: {
                Label(archived ? L("取消封存") : L("封存"), systemImage: archived ? "tray.and.arrow.up" : "archivebox")
            }
        }
        Menu {
            ForEach(telegram.folders, id: \.id) { f in
                let inFolder = chat.positions[.folder(f.id)] != nil
                Button {
                    Task { await telegram.setInFolder(chat.id, folderId: f.id, include: !inFolder) }
                } label: {
                    if inFolder {
                        Label(f.name.text.text, systemImage: "checkmark")
                    } else {
                        Text(f.name.text.text)
                    }
                }
            }
            if !telegram.folders.isEmpty { Divider() }
            Button { editingFolder = FolderEditTarget(folderId: nil, preselect: chat.id) } label: {
                Label(L("新增資料夾…"), systemImage: "folder.badge.plus")
            }
        } label: {
            Label(L("加入到資料夾…"), systemImage: "folder.badge.plus")
        }
        Button { Task { await telegram.markAllRead(in: currentList) } } label: {
            Label(L("全部標示為已讀"), systemImage: "checkmark.message.fill")
        }
        Divider()
        Button { confirmClear = chat } label: {
            Label(L("清除聊天紀錄"), systemImage: "xmark.circle")
        }
        if !telegram.isSavedMessages(chat.id) {
            Button(role: .destructive) { confirmLeave = chat } label: {
                Label(leaveButton(chat), systemImage: "trash")
            }
        }
    }

    private func leaveButton(_ c: ChatItem) -> String {
        if telegram.isChannel(c) { return L("退出頻道") }
        if telegram.isGroupOrChannel(c) { return L("退出群組") }
        return L("刪除聊天")
    }

    private func leaveTitle(_ c: ChatItem) -> String {
        telegram.isGroupOrChannel(c) ? L("確定要退出「%@」？", c.title) : L("確定要刪除與「%@」的聊天？", c.title)
    }

    private func leave(_ c: ChatItem, revoke: Bool) {
        if selection == c.id { selection = nil }
        Task { await telegram.leaveOrDelete(c.id, revoke: revoke) }
    }

    // MARK: - A14 全域搜尋

    private func runGlobalSearch(_ q: String) {
        searchTask?.cancel()
        guard q.trimmingCharacters(in: .whitespaces).count >= 2 else {
            messageResults = []
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found = await telegram.searchAllMessages(q)
            guard !Task.isCancelled else { return }
            messageResults = found
        }
    }

    private func openResult(_ m: Message) {
        telegram.pendingJump[m.chatId] = m.id
        if selection == m.chatId {
            // 已經開著：ChatView 會從 pendingJump 接手
            telegram.objectWillChange.send()
        }
        selection = m.chatId
    }

    /// 搜尋欄只放在聊天列表這一欄上方（資料夾欄從頂端一路到底，跟官方一樣）
    private var chatList: some View {
        VStack(spacing: 0) {
            // 常駐帳號列：多個帳號時才出現，點頭像直接切換，右上角是未讀數
            if accounts.records.count > 1 {
                AccountBar()
                Divider()
            }
            HStack(spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("搜尋 (⌘K)"), text: $search)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                        .onExitCommand { search = ""; searchFocused = false }
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.chatSurface))
                .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                composeMenu
            }
            .padding(.leading, 10).padding(.trailing, 6).padding(.top, 8).padding(.bottom, 6)
            if tab == .contacts {
                ContactsList(search: search)
            } else {
                chatListBody
            }
            bottomBar
        }
        .background(Color.sidebarSurface)
    }


    // MARK: - 底部分頁列（跟官方一樣：聯絡人／聊天／設定；不做電話）

    private enum SidebarTab { case contacts, chats }

    private var bottomBar: some View {
        // 三個圖示靠近一點，膠囊只包住內容並置中（跟官方一樣）
        HStack(spacing: 8) {
            tabButton(.contacts, symbol: "person.crop.circle.fill", help: L("聯絡人"))
            tabButton(.chats, symbol: "bubble.left.and.bubble.right.fill", help: L("聊天"))
            accountMenu
                .frame(width: 52)
        }
        .frame(height: 34)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(Capsule().fill(Color.chatSurface))
        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
        .frame(maxWidth: .infinity)
        .padding(.top, 6).padding(.bottom, 10)
    }

    private func tabButton(_ t: SidebarTab, symbol: String, help: String) -> some View {
        let on = tab == t
        return Button { tab = t } label: {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(on ? AccentTheme.current.color : Color.secondary)
                .frame(width: 52, height: 30)
                .background(Capsule().fill(on ? Color.primary.opacity(0.08) : .clear))
                .overlay(alignment: .topTrailing) {
                    if t == .chats, !on, let n = telegram.unreadChats[.main], n > 0 {
                        Circle().fill(AccentTheme.current.color).frame(width: 7, height: 7).offset(x: -10, y: 4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// 設定分頁：目前帳號的頭像，點開是帳號選單。
    /// 用 AppKit 的 NSMenu 自己組：SwiftUI Menu 在這裡會把項目圖示吃掉，頭像和未讀徽章都出不來
    private var accountMenu: some View {
        Button { showAccountMenu() } label: {
            Image(nsImage: Self.avatarImage(service: telegram, name: accounts.displayName(accounts.activeId), side: 24))
                .frame(width: 52, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MenuAnchor(view: $menuAnchor))
        .help(accounts.displayName(accounts.activeId))
        .task(id: accounts.records.map { accounts.services[$0.id]?.me?.profilePhoto?.small.id ?? 0 }) {
            // 所有帳號的頭像都先抓下來（選單裡要用）
            for r in accounts.records {
                let s = accounts.services[r.id]
                s?.download(s?.me?.profilePhoto?.small, priority: 1)
            }
        }
    }

    private func showAccountMenu() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let actions = MenuActions()

        // 自己的資料與設定
        if let me = telegram.me {
            let head = actions.item(accounts.displayName(accounts.activeId)) { editingProfile = true }
            let phone = TelegramService.formatPhone(me.phoneNumber)
            let handle = me.usernames?.activeUsernames.first.map { "@\($0)" } ?? ""
            head.subtitle = [phone, handle].filter { !$0.isEmpty }.joined(separator: " · ")
            menu.addItem(head)
            menu.addItem(actions.item(L("我的資料…")) { editingProfile = true })
        }
        menu.addItem(actions.item(L("設定…")) { [openSettings] in openSettings() })
        menu.addItem(.separator())
        // 帳號切換改放在聊天列表上方那一排（AccountBar），這裡只留新增
        let add = actions.item(L("新增帳號…")) { [accounts] in accounts.addAccount() }
        add.isEnabled = accounts.addingId == nil && accounts.records.count < AccountManager.maxAccounts
        menu.addItem(add)
        menu.addItem(actions.item(L("登出此帳號…")) { confirmLogout = true })

        guard let anchor = menuAnchor else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        // 從按鈕正上方往上彈出（NSView 座標原點在左下）
        menu.popUp(positioning: nil,
                   at: NSPoint(x: anchor.bounds.midX - menu.size.width / 2, y: anchor.bounds.maxY + menu.size.height + 6),
                   in: anchor)
    }

    /// 帳號圓形頭像（底部分頁列與帳號選單共用）。沒頭像就畫名字首字；
    /// dot：其他帳號有未讀的紅點；check：帳號選單裡標示目前使用中的帳號
    static func avatarImage(service: TelegramService?, name: String, side: CGFloat,
                            dot: Bool = false, check: Bool = false) -> NSImage {
        let photo = service.flatMap { s in
            s.localPath(for: s.me?.profilePhoto?.small).flatMap { ImageCache.image(atPath: $0) }
        }
        let pad: CGFloat = dot || check ? 3 : 0
        let canvas = NSSize(width: side + pad, height: side + pad)
        let accent = NSColor(AccentTheme.current.color)
        let img = NSImage(size: canvas, flipped: false) { _ in
            let circle = NSRect(x: 0, y: 0, width: side, height: side)
            if let photo {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(ovalIn: circle).addClip()
                // 等比填滿（裁掉多的邊）
                let s = photo.size, scale = max(side / max(s.width, 1), side / max(s.height, 1))
                let w = s.width * scale, h = s.height * scale
                photo.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
                NSGraphicsContext.restoreGraphicsState()
            } else if let first = name.trimmingCharacters(in: .whitespaces).first, service?.me != nil {
                accent.setFill(); NSBezierPath(ovalIn: circle).fill()
                let str = NSAttributedString(string: String(first).uppercased(), attributes: [
                    .font: NSFont.systemFont(ofSize: side * 0.48, weight: .semibold),
                    .foregroundColor: NSColor.white,
                ])
                let sz = str.size()
                str.draw(at: NSPoint(x: (side - sz.width) / 2, y: (side - sz.height) / 2))
            } else if let sym = NSImage(systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: side, weight: .regular).applying(.init(hierarchicalColor: .secondaryLabelColor))) {
                sym.draw(in: circle)
            }
            if dot {
                let r = NSRect(x: canvas.width - 9, y: canvas.height - 9, width: 9, height: 9)
                NSColor.windowBackgroundColor.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: -1, dy: -1)).fill()
                NSColor.systemRed.setFill(); NSBezierPath(ovalIn: r).fill()
            }
            if check {
                let d = side * 0.5
                let r = NSRect(x: canvas.width - d, y: 0, width: d, height: d)
                NSColor.windowBackgroundColor.setFill(); NSBezierPath(ovalIn: r.insetBy(dx: -1, dy: -1)).fill()
                accent.setFill(); NSBezierPath(ovalIn: r).fill()
                let mark = NSBezierPath()
                mark.move(to: NSPoint(x: r.minX + d * 0.27, y: r.minY + d * 0.52))
                mark.line(to: NSPoint(x: r.minX + d * 0.44, y: r.minY + d * 0.33))
                mark.line(to: NSPoint(x: r.minX + d * 0.74, y: r.minY + d * 0.68))
                mark.lineWidth = max(1.3, d * 0.14)
                mark.lineCapStyle = .round; mark.lineJoinStyle = .round
                NSColor.white.setStroke(); mark.stroke()
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    /// 新增選單（跟官方一樣：建立群組／秘密聊天／頻道）
    private var composeMenu: some View {
        Menu {
            ForEach([NewChatKind.group, .secret, .channel]) { k in
                Button { creating = k } label: { Label(k.title, systemImage: k.symbol) }
            }
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 15))
                .foregroundStyle(AccentTheme.current.color)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L("新增"))
    }

    /// 滑鼠按下就切換（跟官方一樣），不用等放開
    private func pressChat(_ id: Int64) {
        guard pressingChat != id else { return }
        pressingChat = id
        pressedWasSelected = selection == id
        if !pressedWasSelected {
            telegram.switchStartedAt[id] = .now
            selection = id
        }
    }

    /// 再點一次已選取的聊天：放開時捲到最新訊息
    private func releaseChat(_ id: Int64) {
        if pressedWasSelected, pressingChat == id {
            NotificationCenter.default.post(name: .scrollChatToBottom, object: nil, userInfo: ["chatId": id])
        }
        pressingChat = nil
    }

    private var chatListBody: some View {
        List {
            if search.isEmpty {
                if list == .archive {
                    Button {
                        list = .main
                    } label: {
                        Label(L("返回全部聊天"), systemImage: "chevron.left")
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 4)
                } else if list == .main, archivedCount > 0 {
                    Button {
                        list = .archive
                    } label: {
                        ArchiveRow(count: archivedCount, unread: telegram.unreadChats[.archive] ?? 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(visibleChats) { chat in
                // 包成 Equatable 列：換選取時只有新舊兩列重算，其他列（含右鍵選單）略過
                ChatListRow(
                    row: ChatRow(
                        chat: chat,
                        isSaved: telegram.isSavedMessages(chat.id),
                        pinned: chat.positions[search.isEmpty ? list : .main]?.isPinned ?? false,
                        status: chat.lastMessage.flatMap { telegram.outgoingStatus(of: $0) },
                        muted: telegram.isMuted(chat),
                        typing: telegram.typingText(chatId: chat.id),
                        online: telegram.isOnline(chatId: chat.id),
                        showDraft: !chat.draftText.isEmpty && selection != chat.id,
                        selected: selection == chat.id
                    ),
                    menuKey: search.isEmpty ? list : .main,
                    folders: telegram.folders,
                    onPress: { pressChat(chat.id) },
                    onRelease: { releaseChat(chat.id) },
                    menu: { chatMenu(chat) }
                )
                .equatable()
            }
            if !search.isEmpty, !messageResults.isEmpty {
                Section(L("訊息")) {
                    ForEach(messageResults, id: \.id) { m in
                        Button { openResult(m) } label: {
                            SearchResultRow(message: m)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .background {
            // L7：⌘K 跳到搜尋欄
            Button("") { searchFocused = true }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0).allowsHitTesting(false)
        }
        // T2：淺色模式純白底
        .scrollContentBackground(.hidden)
        .background(Color.sidebarSurface)
        .overlay {
            if visibleChats.isEmpty, search.isEmpty, list != .main {
                Text(list == .archive ? L("沒有封存的聊天") : L("這個資料夾沒有聊天"))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 聊天列表的一列（含按下切換、選取底色、右鍵選單）。
///
/// 只比較顯示用的資料（ChatRow 的內容、右鍵選單依賴的列表）；動作閉包不比較。
/// 換選取時其他列判定沒變就整列略過，不必重建每列的右鍵選單（macOS 會立即建好 NSMenu）。
private struct ChatListRow<Menu: View>: View, Equatable {
    let row: ChatRow
    /// 右鍵選單依目前列表顯示置頂狀態、列出資料夾
    let menuKey: ChatListKey
    let folders: [ChatFolderInfo]
    let onPress: () -> Void
    let onRelease: () -> Void
    @ViewBuilder let menu: () -> Menu

    static func == (a: Self, b: Self) -> Bool {
        a.row == b.row && a.menuKey == b.menuKey && a.folders == b.folders
    }

    var body: some View {
        row
            // L3：選取列用主題色圓角底＋白字（不用系統選取色）。
            // 底色畫在列的內容上、不用 listRowBackground：聊天因新訊息重新排序時，
            // List 的列背景會留在舊位置沒更新，變成白字配白底
            // 往外延伸到原本列背景的大小（左右各 10、上下各 3.5）
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(row.selected ? AnyShapeStyle(AccentTheme.current.color) : AnyShapeStyle(Color.clear))
                    .padding(.horizontal, -10).padding(.vertical, -3.5)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in onPress() }
                    .onEnded { _ in onRelease() }
            )
            .listRowBackground(Color.clear)
            .contextMenu { menu() }
    }
}

/// 左側資料夾欄：「全部」＋使用者在 Telegram 設定的資料夾（雲端同步），附未讀徽章
private struct FolderRail: View {
    @EnvironmentObject private var telegram: TelegramService
    @Binding var selection: ChatListKey
    @AppStorage(UIScale.key) private var ui = UIScale.default
    let onNew: () -> Void
    let onEdit: (Int) -> Void
    let onDelete: (Int) -> Void

    private struct Item: Identifiable {
        let key: ChatListKey
        let name: String
        let icon: String
        var id: ChatListKey { key }
    }

    /// 「全部」依 mainListPosition 插在使用者設定的位置
    private var items: [Item] {
        var result = telegram.folders.map {
            Item(key: .folder($0.id), name: $0.name.text.text, icon: FolderIcons.symbol(for: $0.icon.name))
        }
        let all = Item(key: .main, name: L("全部"), icon: "bubble.left.and.bubble.right.fill")
        result.insert(all, at: min(max(telegram.mainListPosition, 0), result.count))
        return result
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(items) { item in
                    Button {
                        selection = item.key
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon)
                                .font(.system(size: 22 * ui))
                                .frame(width: 34 * ui, height: 28 * ui)
                                .overlay(alignment: .topTrailing) {
                                    badge(for: item.key)
                                }
                            Text(item.name)
                                .font(.system(size: 10.5 * ui, weight: selection == item.key ? .semibold : .regular))
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 64 * ui)
                        .foregroundStyle(selection == item.key ? AccentTheme.current.color : .secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.name)
                    .contextMenu {
                        Button(L("全部標示為已讀")) { Task { await telegram.markAllRead(in: item.key) } }
                        if case .folder(let id) = item.key {
                            Divider()
                            Button(L("編輯資料夾…")) { onEdit(id) }
                            Button(L("往上移")) { Task { await telegram.moveFolder(id, by: -1) } }
                                .disabled(telegram.folders.first?.id == id)
                            Button(L("往下移")) { Task { await telegram.moveFolder(id, by: 1) } }
                                .disabled(telegram.folders.last?.id == id)
                            Divider()
                            Button(L("刪除資料夾"), role: .destructive) { onDelete(id) }
                        }
                    }
                }
            }
            .padding(.vertical, 12)

            Button(action: onNew) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 34, height: 30)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(L("新增資料夾"))
            .padding(.bottom, 12)
        }
        // 至少 84pt：左上角紅黃綠三顆視窗按鈕要完整落在這一欄裡
        .frame(width: max(84, 72 * ui))
    }

    @ViewBuilder
    private func badge(for key: ChatListKey) -> some View {
        let n = telegram.unreadChats[key] ?? 0
        if n > 0 {
            Text(n > 99 ? "99+" : "\(n)")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4).padding(.vertical, 1)
                .background(Capsule().fill(Color.gray))
                .offset(x: 8, y: -6)
        }
    }

}

private struct ArchiveRow: View {
    let count: Int
    let unread: Int
    @AppStorage(UIScale.key) private var ui = UIScale.default
    @AppStorage(ListDensity.key) private var density = ListDensity.standard

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox.fill")
                .font(.system(size: 18 * density.avatar / 44 * ui))
                .foregroundStyle(.white)
                .frame(width: density.avatar * ui, height: density.avatar * ui)
                .background(Circle().fill(Color.gray.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("封存的聊天")).font(.headline)
                Text(L("%d 個聊天", count)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.gray))
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .padding(.vertical, density.padding * ui)
        .contentShape(Rectangle())
    }
}

private struct ChatRow: View, Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.chat == b.chat && a.isSaved == b.isSaved && a.pinned == b.pinned && a.status == b.status
            && a.muted == b.muted && a.typing == b.typing && a.online == b.online
            && a.showDraft == b.showDraft && a.selected == b.selected
    }

    let chat: ChatItem
    /// 跟自己的聊天：顯示書籤圖示與「儲存的訊息」，跟官方 App 一樣
    let isSaved: Bool
    let pinned: Bool
    /// 最後一則是自己發的才有：時間前顯示 ✓ / ✓✓
    let status: OutgoingStatus?
    /// B2：靜音（未讀數變灰、名稱旁顯示靜音圖示）
    let muted: Bool
    /// A10：有人正在輸入時取代預覽文字
    let typing: String?
    /// A10：私聊對象上線中（頭像右下角綠點）
    let online: Bool
    /// A9：有草稿且不是目前開著的聊天
    let showDraft: Bool
    /// L3：選取中（主題色底、白字）
    var selected: Bool = false
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.colorScheme) private var scheme
    @AppStorage(UIScale.key) private var ui = UIScale.default
    @AppStorage(ListDensity.key) private var density = ListDensity.standard

    private var avatarSize: CGFloat { density.avatar * ui }
    private var chatIsSecret: Bool { if case .chatTypeSecret? = chat.type { return true } else { return false } }

    // 選取時文字一律白色
    private var primaryStyle: AnyShapeStyle { selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary) }
    private var secondaryStyle: AnyShapeStyle { selected ? AnyShapeStyle(Color.white.opacity(0.85)) : AnyShapeStyle(.secondary) }

    /// L2：群組（不含頻道）最後一則的傳送者；自己發的顯示「您」
    private var groupSender: (id: Int64, name: String, photo: File?)? {
        guard let m = chat.lastMessage else { return nil }
        switch chat.type {
        case .chatTypeBasicGroup?: break
        case .chatTypeSupergroup(let g)? where !g.isChannel: break
        default: return nil
        }
        let s = telegram.senderAvatar(of: m)
        return (s.id, m.isOutgoing ? L("您") : s.title, s.photo)
    }

    /// 相簿：最後一張通常沒說明，從已載入的同一組照片找說明（官方預覽也是顯示相簿說明）
    private func albumCaption(_ m: Message) -> String? {
        let aid = m.mediaAlbumId.rawValue
        guard aid != 0 else { return nil }
        for x in telegram.messages[m.chatId] ?? [] where x.mediaAlbumId.rawValue == aid {
            if case .messagePhoto(let p) = x.content, !p.caption.text.isEmpty { return p.caption.text }
            if case .messageVideo(let v) = x.content, !v.caption.text.isEmpty { return v.caption.text }
        }
        return nil
    }

    /// L6：照片／影片的預覽小縮圖
    private var previewThumb: Minithumbnail? {
        switch chat.lastMessage?.content {
        case .messagePhoto(let p)?: return p.photo.minithumbnail
        case .messageVideo(let v)?: return v.video.minithumbnail
        case .messageAnimation(let a)?: return a.animation.minithumbnail
        default: return nil
        }
    }

    /// 有縮圖時文字只放說明（沒說明就寫「圖片」「影片」），不再重複「🖼️ 圖片」
    private var previewText: String {
        guard let m = chat.lastMessage else { return "" }
        if m.content.isService { return telegram.serviceText(m) }
        if previewThumb != nil {
            switch m.content {
            case .messagePhoto(let p): return p.caption.text.isEmpty ? (albumCaption(m) ?? L("圖片")) : p.caption.text
            case .messageVideo(let v): return v.caption.text.isEmpty ? L("影片") : v.caption.text
            case .messageAnimation(let a): return a.caption.text.isEmpty ? "GIF" : a.caption.text
            default: break
            }
        }
        return m.content.previewText
    }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if isSaved {
                    SavedMessagesAvatar(size: avatarSize)
                } else {
                    Avatar(
                        title: chat.title, id: chat.id,
                        photo: chat.photo?.small, minithumbnail: chat.photo?.minithumbnail, size: avatarSize
                    )
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if online {
                    Circle().fill(Color.green)
                        .frame(width: max(9, avatarSize * 0.27), height: max(9, avatarSize * 0.27))
                        .overlay(Circle().strokeBorder(selected ? AccentTheme.current.color : Color.sidebarSurface, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: density.lineSpacing) {
                HStack(spacing: 4) {
                    if case .chatTypeSecret? = chat.type {
                        Image(systemName: "lock.fill").font(.system(size: 10.5 * ui))
                            .foregroundStyle(selected ? Color.white : Color.green)
                    }
                    Text(isSaved ? L("儲存的訊息") : chat.title).font(.system(size: 13.5 * ui, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(chatIsSecret && !selected ? AnyShapeStyle(Color.green) : primaryStyle)
                    if muted {
                        Image(systemName: "speaker.slash.fill").font(.system(size: 10 * ui))
                            .foregroundStyle(selected ? AnyShapeStyle(Color.white.opacity(0.7)) : AnyShapeStyle(.tertiary))
                    }
                    if pinned {
                        Image(systemName: "pin.fill").font(.system(size: 10 * ui)).foregroundStyle(secondaryStyle)
                    }
                    Spacer()
                    if let status {
                        StatusTicks(status: status, color: selected ? .white : .green)
                    }
                    if let m = chat.lastMessage {
                        Text(Self.timeText(m.dateValue))
                            .font(.system(size: 11 * ui).monospacedDigit()).foregroundStyle(secondaryStyle)
                    }
                }
                HStack(alignment: (density.previewLines > 1 || groupSender != nil) ? .bottom : .center, spacing: 4) {
                    preview
                    Spacer()
                    if chat.unreadMentionCount > 0 {
                        // 有人 @我：藍色 @ 標記（就算聊天靜音也顯示）
                        Text("@")
                            .font(.system(size: 11 * ui, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 20 * ui, height: 20 * ui)
                            .background(Circle().fill(AccentTheme.current.color))
                    }
                    if chat.unreadCount > 0 {
                        Text(chat.unreadCount > 999 ? "999+" : "\(chat.unreadCount)")
                            .font(.system(size: 10.5 * ui, weight: .bold))
                            .foregroundStyle(selected ? AccentTheme.current.color : .white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(selected ? AnyShapeStyle(Color.white)
                                                       : muted ? AnyShapeStyle(Color.gray) : AnyShapeStyle(.tint)))
                    }
                }
            }
        }
        .padding(.vertical, density.padding * ui)
    }

    /// 預覽：正在輸入 > 草稿 > 最後一則訊息（群組多一行傳送者）
    @ViewBuilder
    private var preview: some View {
        if let typing {
            Text(typing).font(.system(size: 12.5 * ui)).foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(.tint)).lineLimit(1)
        } else if showDraft {
            (Text(L("草稿：")).foregroundStyle(selected ? Color.white : Color.red) + Text(chat.draftText).foregroundStyle(secondaryStyle))
                .font(.system(size: 12.5 * ui)).lineLimit(density.previewLines)
        } else if let g = groupSender, density != .compact {
            // L2：傳送者（小頭像＋名字）一行、訊息一行
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if chat.lastMessage?.isOutgoing != true {
                        Avatar(title: g.name, id: g.id, photo: g.photo, size: 15 * ui)
                    }
                    Text(g.name).font(.system(size: 12.5 * ui)).foregroundStyle(primaryStyle).lineLimit(1)
                }
                messageLine(lines: 1)
            }
        } else if let g = groupSender {
            // 緊湊：「名字：訊息」一行
            (Text(g.name + "：").foregroundStyle(primaryStyle) + Text(previewText).foregroundStyle(secondaryStyle))
                .font(.system(size: 12.5 * ui)).lineLimit(1)
        } else {
            messageLine(lines: density.previewLines)
        }
    }

    /// 訊息預覽：照片／影片前面加小縮圖（L6）
    private func messageLine(lines: Int) -> some View {
        HStack(spacing: 4) {
            if let t = previewThumb, let img = ImageCache.image(minithumbnail: t) {
                Image(nsImage: img).resizable().scaledToFill()
                    .frame(width: 16 * ui, height: 16 * ui)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
            }
            Text(previewText)
                .font(.system(size: 12.5 * ui)).foregroundStyle(secondaryStyle).lineLimit(lines)
                .multilineTextAlignment(.leading)
        }
    }

    /// L5：今天顯示時間（預設 24 小時制），之前顯示日期
    static func timeText(_ date: Foundation.Date) -> String {
        Calendar.current.isDateInToday(date)
            ? TimeFormat.short(date)
            : date.formatted(.dateTime.month(.defaultDigits).day())
    }
}

/// 全域搜尋的一筆訊息結果：聊天頭像＋名稱＋訊息摘要＋日期
private struct SearchResultRow: View {
    @EnvironmentObject private var telegram: TelegramService
    let message: Message

    var body: some View {
        let chat = telegram.chats[message.chatId]
        HStack(spacing: 10) {
            Avatar(title: chat?.title ?? "?", id: message.chatId, photo: chat?.photo?.small,
                   minithumbnail: chat?.photo?.minithumbnail, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(telegram.isSavedMessages(message.chatId) ? L("儲存的訊息") : (chat?.title ?? ""))
                        .font(.subheadline.bold()).lineLimit(1)
                    Spacer()
                    Text(message.dateValue, format: .dateTime.month(.defaultDigits).day())
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(message.content.previewText).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// B1「預覽」：唯讀看最近的訊息，不開啟聊天、不標為已讀
struct ChatPreview: View {
    @EnvironmentObject private var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    let chat: ChatItem
    let onOpen: () -> Void
    @State private var items: [Message] = []
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(telegram.isSavedMessages(chat.id) ? L("儲存的訊息") : chat.title).font(.headline).lineLimit(1)
                Spacer()
                Button(L("開啟聊天")) { dismiss(); onOpen() }
                Button(L("關閉")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(items, id: \.id) { m in
                            HStack {
                                if m.isOutgoing { Spacer(minLength: 60) }
                                VStack(alignment: .leading, spacing: 2) {
                                    if !m.isOutgoing, chat.id < 0 {
                                        Text(telegram.senderAvatar(of: m).title).font(.caption.bold()).foregroundStyle(.tint)
                                    }
                                    Text(m.content.previewText).textSelection(.enabled)
                                    Text(m.dateValue, format: .dateTime.month(.defaultDigits).day().hour().minute())
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 10)
                                    .fill(m.isOutgoing ? AccentTheme.current.color.opacity(0.18) : Color.secondary.opacity(0.12)))
                                if !m.isOutgoing { Spacer(minLength: 60) }
                            }
                            .id(m.id)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: items.count) { _, _ in
                    if let last = items.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                }
            }
            .overlay { if !loaded { ProgressView() } }
        }
        .frame(width: 440, height: 520)
        .task {
            items = await telegram.previewHistory(chat.id)
            loaded = true
        }
    }
}

/// 底部「聯絡人」分頁：上線中的排前面，點一下開私聊
private struct ContactsList: View {
    @EnvironmentObject private var telegram: TelegramService
    @AppStorage(UIScale.key) private var ui = UIScale.default
    let search: String
    @State private var contacts: [Int64] = []
    @State private var loaded = false

    private func isOnline(_ id: Int64) -> Bool {
        if case .userStatusOnline? = telegram.userStatus[id] { return true }
        return false
    }

    private var visible: [Int64] {
        let base = contacts.filter { $0 != telegram.me?.id }
        let filtered = search.isEmpty ? base : base.filter { id in
            telegram.userDisplayName(id).localizedCaseInsensitiveContains(search)
                || (telegram.users[id]?.usernames?.activeUsernames ?? []).contains { $0.localizedCaseInsensitiveContains(search) }
        }
        // 上線中優先，其餘維持名字順序
        return filtered.filter(isOnline) + filtered.filter { !isOnline($0) }
    }

    var body: some View {
        List(visible, id: \.self) { id in
            let u = telegram.users[id]
            Button {
                Task { await telegram.openUser(id) }
            } label: {
                HStack(spacing: 10) {
                    Avatar(title: telegram.userDisplayName(id), id: id,
                           photo: u?.profilePhoto?.small, minithumbnail: u?.profilePhoto?.minithumbnail, size: 40 * ui)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(telegram.userDisplayName(id))
                            .font(.system(size: 14 * ui, weight: .medium))
                            .lineLimit(1)
                        Text(telegram.statusText(userId: id))
                            .font(.system(size: 12 * ui))
                            .foregroundStyle(isOnline(id) ? AccentTheme.current.color : .secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .scrollContentBackground(.hidden)
        .background(Color.sidebarSurface)
        .overlay {
            if !loaded {
                ProgressView()
            } else if visible.isEmpty {
                Text(contacts.isEmpty ? L("沒有聯絡人") : L("找不到符合的聯絡人"))
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            contacts = await telegram.loadContacts()
            loaded = true
        }
    }
}

/// NSMenu 項目的動作：把 closure 包成 target/action
private final class MenuActions: NSObject {
    private var handlers: [() -> Void] = []

    func item(_ title: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = self   // target 是 weak，由項目自己留住這個物件
        item.tag = handlers.count
        handlers.append(handler)
        return item
    }

    @objc private func run(_ sender: NSMenuItem) { handlers[sender.tag]() }
}

/// 抓到 SwiftUI 按鈕底下的 NSView，讓 NSMenu 知道要從哪裡彈出
private struct MenuAnchor: NSViewRepresentable {
    @Binding var view: NSView?
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { view = v }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 聊天列表上方的帳號列：每個帳號一個頭像＋名字，右上角未讀數（超過 99 顯示 99+），點一下切換
private struct AccountBar: View {
    @EnvironmentObject private var accounts: AccountManager

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(accounts.records) { r in
                    if let s = accounts.services[r.id] {
                        AccountChip(service: s, name: accounts.displayName(r.id), active: r.id == accounts.activeId) {
                            accounts.activate(r.id)
                        }
                    }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
        }
    }
}

/// 單一帳號：各自監看自己的 TelegramService，未讀數與頭像下載完都會即時更新
private struct AccountChip: View {
    @ObservedObject var service: TelegramService
    let name: String
    let active: Bool
    let onTap: () -> Void

    var body: some View {
        let accent = AccentTheme.current.color
        Button(action: onTap) {
            VStack(spacing: 3) {
                Image(nsImage: MainView.avatarImage(service: service, name: name, side: 34))
                    .padding(2)
                    .overlay(Circle().strokeBorder(active ? accent : .clear, lineWidth: 2))
                    .overlay(alignment: .topTrailing) {
                        let n = service.dockUnread
                        if n > 0 {
                            Text(n > 99 ? "99+" : "\(n)")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4).frame(minWidth: 17, minHeight: 17)
                                .background(Capsule().fill(Color.red))
                                .overlay(Capsule().strokeBorder(Color.sidebarSurface, lineWidth: 1.5))
                                .fixedSize()
                                .offset(x: 8, y: -3)
                        }
                    }
                Text(name)
                    .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? accent : .secondary)
                    .lineLimit(1)
            }
            .frame(width: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .task(id: service.me?.profilePhoto?.small.id) {
            service.download(service.me?.profilePhoto?.small, priority: 1)
        }
    }
}
