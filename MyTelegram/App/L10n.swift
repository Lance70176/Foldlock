import Foundation
import SwiftUI

/// App 介面語言：預設跟隨系統，可改成繁中／英文／日文（設定 → 一般）
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, zhHant, en, ja

    var id: String { rawValue }

    /// 選單上的名稱：各語言用自己的文字顯示，切錯了也找得回來
    var menuName: String {
        switch self {
        case .system: return L("跟隨系統")
        case .zhHant: return "繁體中文"
        case .en: return "English"
        case .ja: return "日本語"
        }
    }
}

/// 實際使用的語言（system 會解析成這三種之一）
enum ResolvedLanguage: String {
    case zh, en, ja

    var locale: Locale {
        switch self {
        case .zh: return Locale(identifier: "zh-Hant-TW")
        case .en: return Locale(identifier: "en-US")
        case .ja: return Locale(identifier: "ja-JP")
        }
    }

    /// 系統偏好語言 → 中文（任何 zh）、日文、其他一律英文
    static var fromSystem: ResolvedLanguage {
        let first = Locale.preferredLanguages.first?.lowercased() ?? "en"
        if first.hasPrefix("zh") { return .zh }
        if first.hasPrefix("ja") { return .ja }
        return .en
    }
}

final class LanguageManager: ObservableObject {
    static let shared = LanguageManager()
    private static let key = "app.language"

    /// L() 在任何執行緒都可能被呼叫，所以實際語言另存一份靜態值
    nonisolated(unsafe) static var current: ResolvedLanguage = resolve(
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    )

    @Published var choice: AppLanguage {
        didSet {
            UserDefaults.standard.set(choice.rawValue, forKey: Self.key)
            Self.current = Self.resolve(choice)
            resolved = Self.current
        }
    }
    /// 變動時整個畫面以 .id(resolved) 重建，所有文字立即換語言
    @Published private(set) var resolved: ResolvedLanguage

    private init() {
        choice = AppLanguage(rawValue: UserDefaults.standard.string(forKey: Self.key) ?? "") ?? .system
        resolved = Self.current
    }

    static func resolve(_ c: AppLanguage) -> ResolvedLanguage {
        switch c {
        case .system: return .fromSystem
        case .zhHant: return .zh
        case .en: return .en
        case .ja: return .ja
        }
    }
}

/// 取得介面文字：以繁中原文當 key，依目前語言回傳翻譯；查不到就用原文
func L(_ zh: String) -> String {
    switch LanguageManager.current {
    case .zh: return zh
    case .en: return L10nTable.en[zh] ?? zh
    case .ja: return L10nTable.ja[zh] ?? zh
    }
}

/// 有變數的文字：key 用 %@ / %d 佔位
func L(_ zh: String, _ args: CVarArg...) -> String {
    String(format: L(zh), locale: LanguageManager.current.locale, arguments: args)
}

enum L10nTable {
    // MARK: English
    static let en: [String: String] = [
        // 一般
        "跟隨系統": "System Default",
        "一般": "General",
        "App 鎖": "App Lock",
        "語言": "Language",
        "介面語言": "Interface language",
        "切換後立即生效。": "Takes effect immediately.",
        "好": "OK",
        "取消": "Cancel",
        "下一步": "Next",
        "發生錯誤": "Error",
        "未知錯誤": "Unknown error",
        "Keychain 錯誤：%@（%d）": "Keychain error: %@ (%d)",
        "連線中…": "Connecting…",
        "立即鎖定": "Lock Now",
        // 登入
        "設定 Telegram API 金鑰": "Set Up Telegram API Keys",
        "到 my.telegram.org → API development tools 建立 App 後，\n把 api_id 與 api_hash 填在下面。只會存在這台 Mac 的 Keychain。":
            "Create an app at my.telegram.org → API development tools,\nthen enter its api_id and api_hash below. They are stored only in this Mac's Keychain.",
        "開啟 my.telegram.org": "Open my.telegram.org",
        "api_id（數字）": "api_id (number)",
        "api_hash（32 位英數字）": "api_hash (32 characters)",
        "格式不正確：api_id 應為數字，api_hash 應為 32 位英數字":
            "Invalid format: api_id must be a number and api_hash 32 hex characters",
        "儲存並繼續": "Save and Continue",
        "無法登入": "Can't Sign In",
        "輸入手機號碼": "Enter Your Phone Number",
        "含國碼，例如 +886912345678。登入後會建立一個獨立的新授權，不影響其他裝置。":
            "Include the country code, e.g. +886912345678. Signing in creates a new, separate session that doesn't affect your other devices.",
        "輸入驗證碼": "Enter the Code",
        "驗證碼已傳送到 %@ 的 Telegram（其他已登入的裝置）。":
            "The code was sent to Telegram on your other devices signed in as %@.",
        "登入": "Sign In",
        "輸入兩步驟驗證密碼": "Enter Your Two-Step Verification Password",
        "此帳號有設定雲端密碼。": "This account has a cloud password.",
        "提示：%@": "Hint: %@",
        "密碼": "Password",
        "此手機號碼尚未註冊 Telegram，請先用官方 App 註冊。":
            "This number isn't registered with Telegram. Please sign up in the official app first.",
        "請改用手機號碼登入（QR 登入尚未實作）。": "Please sign in with your phone number (QR login isn't supported yet).",
        "此帳號需要 Email 驗證，尚未實作。": "This account requires email verification, which isn't supported yet.",
        "此帳號需要 Premium 才能登入，尚未實作。": "This account requires Premium to sign in, which isn't supported yet.",
        // 主畫面
        "全部": "All",
        "搜尋聊天": "Search chats",
        "登出此裝置": "Log Out of This Device",
        "選擇一個聊天開始傳訊息": "Select a chat to start messaging",
        "封存的聊天": "Archived Chats",
        "%d 個聊天": "%d chats",
        "返回全部聊天": "Back to All Chats",
        "沒有封存的聊天": "No archived chats",
        "這個資料夾沒有聊天": "No chats in this folder",
        // 聊天室
        "輸入訊息…": "Message…",
        "回覆": "Reply",
        "回覆 %@": "Reply to %@",
        "取消回覆": "Cancel reply",
        "複製文字": "Copy Text",
        "跳到原訊息": "Jump to original message",
        "搜尋": "Search",
        "退出這個頻道？": "Leave this channel?",
        "退出這個群組？": "Leave this group?",
        "%d 位管理員": "%d admins",
        "簡介": "Description",
        "公開連結": "Public link",
        "邀請連結": "Invite link",
        "成員": "Members",
        "這個群組隱藏了成員列表。": "This group hides its member list.",
        "搜尋成員": "Search members",
        "沒有可顯示的成員。": "No members to show.",
        "找不到符合的成員。": "No matching members.",
        "只顯示前 %d 位，請用搜尋找其他成員。": "Showing the first %d members. Use search to find others.",
        "已刪除的帳號": "Deleted Account",
        "擁有者": "Owner",
        "管理員": "Admin",
        "頻道資訊": "Channel Info",
        "群組資訊": "Group Info",
        "播放": "Play",
        "暫停": "Pause",
        "播放速度": "Playback speed",
        "你": "You",
        "下載中…": "Downloading…",
        "點一下開啟原圖": "Click to open the full image",
        "點一下播放": "Click to play",
        "傳送中": "Sending",
        "傳送失敗": "Failed to send",
        "已送出": "Sent",
        "已讀": "Read",
        // 訊息預覽
        "🖼 圖片": "🖼 Photo",
        "🎬 影片": "🎬 Video",
        "🎤 語音訊息": "🎤 Voice message",
        "📹 影片訊息": "📹 Video message",
        "%@ 貼圖": "%@ Sticker",
        "📍 位置": "📍 Location",
        "📞 通話": "📞 Call",
        "加入了群組": "joined the group",
        "透過連結加入群組": "joined via invite link",
        "離開了群組": "left the group",
        "置頂了一則訊息": "pinned a message",
        "（不支援的訊息類型）": "(Unsupported message type)",
        // 鎖定畫面
        "MyTG 已鎖定": "MyTG Is Locked",
        "輸入密碼解鎖": "Enter your passcode to unlock",
        "使用 Touch ID": "Use Touch ID",
        "密碼錯誤，再錯 %d 次將暫時停用": "Wrong passcode. %d more attempts before a temporary lockout",
        "錯誤次數過多，請於 %d 秒後再試": "Too many attempts. Try again in %d seconds",
        "解鎖 MyTG": "unlock MyTG",
        "輸入密碼": "Enter Passcode",
        // 密碼設定
        "4 位數字": "4 digits",
        "6 位數字": "6 digits",
        "8 位數字": "8 digits",
        "不限長度": "Any length",
        "密碼類型": "Passcode type",
        "設定密碼": "Set Passcode",
        "變更密碼": "Change Passcode",
        "設定自動登出密碼": "Set Logout Passcode",
        "變更自動登出密碼": "Change Logout Passcode",
        "請先輸入主密碼": "Enter your main passcode first",
        "請先輸入目前的密碼": "Enter your current passcode first",
        "自動登出密碼（需與主密碼不同）": "logout passcode (must differ from the main passcode)",
        "新密碼": "new passcode",
        "輸入%@，任意長度，按 Enter 繼續": "Enter a %@ of any length, then press Return",
        "輸入 %d 位數字%@": "Enter a %d-digit %@",
        "再輸入一次確認": "Enter it again to confirm",
        "密碼錯誤": "Wrong passcode",
        "密碼格式不符": "Passcode format doesn't match",
        "兩次輸入不一致，請重新設定": "The passcodes don't match. Please try again",
        "請先設定主密碼": "Set a main passcode first",
        "自動登出密碼不能和主密碼相同": "The logout passcode can't be the same as the main passcode",
        "格式需與主密碼相同": "Must use the same format as the main passcode",
        // 偏好設定
        "啟用 App 鎖": "Enable App Lock",
        "設定密碼…": "Set Passcode…",
        "變更密碼…": "Change Passcode…",
        "移除密碼": "Remove Passcode",
        "尚未設定密碼。設定後即可啟用 App 鎖。": "No passcode yet. Set one to enable App Lock.",
        "確定要移除密碼？": "Remove the passcode?",
        "移除並停用 App 鎖": "Remove and Disable App Lock",
        "自動登出密碼": "Logout passcode",
        "已設定": "Set",
        "變更…": "Change…",
        "移除": "Remove",
        "設定自動登出密碼…": "Set Logout Passcode…",
        "在鎖定畫面輸入這組密碼，畫面會像正常解鎖，但同時登出 MyTG 並刪除本機訊息資料，回到登入頁。只會登出這台 Mac 上的 MyTG，不影響手機或其他裝置。位數與主密碼相同。":
            "Entering this passcode on the lock screen looks like a normal unlock, but logs MyTG out and deletes local message data, returning to the sign-in screen. Only MyTG on this Mac is logged out; your phone and other devices are not affected. It uses the same number of digits as the main passcode.",
        "自動鎖定": "Auto-Lock",
        "閒置時自動鎖定": "Lock automatically when idle",
        "閒置多久後鎖定": "Lock after",
        "怎樣算有在使用": "Counts as activity",
        "只算傳送訊息": "Sending messages only",
        "任何操作（鍵盤、滑鼠、捲動）": "Any input (keyboard, mouse, scrolling)",
        "超過設定時間沒有傳出訊息就會上鎖。關閉自動鎖定後，開啟 App 與按 ⌘L 仍會上鎖。":
            "Locks when no message has been sent for the set time. With auto-lock off, MyTG still locks at launch and with ⌘L.",
        "超過設定時間沒有任何操作就會上鎖。關閉自動鎖定後，開啟 App 與按 ⌘L 仍會上鎖。":
            "Locks when there has been no input for the set time. With auto-lock off, MyTG still locks at launch and with ⌘L.",
        "已關閉閒置自動鎖定。開啟 App 與按 ⌘L 仍會上鎖。": "Idle auto-lock is off. MyTG still locks at launch and with ⌘L.",
        "5 分鐘": "5 minutes",
        "20 分鐘": "20 minutes",
        "1 小時": "1 hour",
        "2 小時": "2 hours",
        "4 小時": "4 hours",
        "1 週": "1 week",
        "攝影機偵測": "Camera Detection",
        "偵測到兩個人以上時鎖定": "Lock when two or more people are detected",
        "加強偵測（人臉＋上半身，抓得到側臉）": "Enhanced detection (faces + upper bodies, catches side profiles)",
        "攝影機權限已被拒絕": "Camera access was denied",
        "打開系統設定": "Open System Settings",
        "目前偵測到": "Currently detected",
        "%d 人": "%d people",
        "在本機用 Apple Vision 計算畫面中的人數，影像不存檔、不上傳。平常每秒分析 1 次，發現多人時加速確認，連續 1.5 秒都是兩人以上才鎖定。偵測期間攝影機綠燈會亮著；上鎖後會關閉攝影機。":
            "Counts people on-device with Apple Vision; images are never saved or uploaded. Analyzes once per second, checks faster when several people appear, and locks only after two or more people are seen for 1.5 seconds. The camera light stays on while detecting; the camera turns off once locked.",
        "解鎖": "Unlock",
        "使用 Touch ID 解鎖": "Unlock with Touch ID",
        "這台 Mac 沒有可用的 Touch ID，只能用密碼解鎖。": "Touch ID isn't available on this Mac. Use your passcode to unlock.",
        // 圖片檢視器、儲存的訊息、文字大小
        "儲存的訊息": "Saved Messages",
        "儲存圖片…": "Save Image…",
        "用預覽程式開啟": "Open in Preview",
        "關閉": "Close",
        "訊息文字大小": "Message Text Size",
        "這是訊息文字的大小預覽。": "This is how message text will look.",
        "恢復預設大小": "Reset to Default",
        "也可以用 ⌘＋ / ⌘－ 調整，⌘0 恢復預設。": "You can also use ⌘+ / ⌘− to adjust, and ⌘0 to reset.",
        "放大文字": "Increase Text Size",
        "縮小文字": "Decrease Text Size",
        "實際大小": "Actual Size",
        // 載入更早訊息、分隔線、附件、通知
        "載入更早的訊息": "Load earlier messages",
        "今天": "Today",
        "昨天": "Yesterday",
        "未讀訊息": "Unread Messages",
        "跳到最新訊息": "Jump to latest message",
        "附加圖片或檔案": "Attach photos or files",
        "加上說明…": "Add a caption…",
        "選擇要傳送的圖片或檔案": "Choose photos or files to send",
        "放開以加入附件": "Drop to attach",
        "你有一則新訊息": "You have a new message",
        "新訊息": "New message",
        // 編輯、刪除
        "編輯": "Edit",
        "刪除": "Delete",
        "編輯訊息": "Edit Message",
        "取消編輯": "Cancel editing",
        "已編輯": "edited",
        "刪除訊息？": "Delete message?",
        "為所有人刪除": "Delete for Everyone",
        "只為我刪除": "Delete for Me",
        "這則訊息已經不能編輯了": "This message can no longer be edited",
        "這則訊息不能刪除": "This message can't be deleted",
        // 草稿、正在輸入、上線狀態
        "草稿：": "Draft: ",
        "正在輸入…": "typing…",
        "正在傳送照片…": "sending a photo…",
        "正在傳送影片…": "sending a video…",
        "正在傳送檔案…": "sending a file…",
        "正在錄音…": "recording audio…",
        "正在選貼圖…": "choosing a sticker…",
        "%d 人正在輸入…": "%d people are typing…",
        "上線中": "online",
        "最後上線 %@": "last seen %@",
        "最近上線": "last seen recently",
        "一週內上線": "last seen within a week",
        "一個月內上線": "last seen within a month",
        "很久以前上線": "last seen a long time ago",
        "機器人": "bot",
        "%d 位成員": "%d members",
        "%d 位訂閱者": "%d subscribers",
        // 檔案
        "點一下開啟": "Click to open",
        "點一下下載並開啟": "Click to download and open",
        // 右鍵選單、轉傳、個人資料
        "拷貝文字": "Copy Text",
        "拷貝訊息連結": "Copy Message Link",
        "置頂": "Pin",
        "取消置頂": "Unpin",
        "轉傳": "Forward",
        "轉傳到…": "Forward to…",
        "查看資訊": "View info",
        "訊息": "Message",
        "分享": "Share",
        "用戶名稱": "Username",
        "手機號碼": "Phone",
        "個人簡介": "Bio",
        "共同群組（%d）": "Groups in Common (%d)",
        "拷貝": "Copy",
        "已拷貝 %@": "Copied %@",
        // 聊天列表右鍵選單
        "在新視窗中開啟": "Open in New Window",
        "開啟通知": "Unmute",
        "關閉通知": "Mute",
        "8 小時": "8 hours",
        "2 天": "2 days",
        "永久": "Forever",
        "標示為已讀": "Mark as Read",
        "標示為未讀": "Mark as Unread",
        "預覽": "Preview",
        "封存": "Archive",
        "取消封存": "Unarchive",
        "加入到資料夾…": "Add to Folder…",
        "清除聊天紀錄": "Clear History",
        "清除「%@」的聊天紀錄？": "Clear the history of “%@”?",
        "清除": "Clear",
        "也為對方清除": "Also clear for the other person",
        "退出群組": "Leave Group",
        "退出頻道": "Leave Channel",
        "刪除聊天": "Delete Chat",
        "也為對方刪除": "Also delete for the other person",
        "確定要退出「%@」？": "Leave “%@”?",
        "確定要刪除與「%@」的聊天？": "Delete the chat with “%@”?",
        "開啟聊天": "Open Chat",
        "聊天": "Chat",
        // 置頂訊息、搜尋、外觀
        "置頂訊息": "Pinned Message",
        "跳到置頂訊息": "Jump to pinned message",
        "隱藏置頂訊息": "Hide pinned message",
        "在此聊天中搜尋": "Search this chat",
        "沒有結果": "No results",
        "較舊的結果": "Older result",
        "較新的結果": "Newer result",
        "完成": "Done",
        "外觀": "Appearance",
        "淺色": "Light",
        "深色": "Dark",
        // 表情面板
        "表情符號、貼圖、GIF": "Emoji, stickers & GIFs",
        "表情符號": "Emoji",
        "貼圖": "Stickers",
        "最近使用過": "Recently Used",
        "還沒有安裝任何貼圖": "No stickers installed yet",
        "還沒有收藏任何 GIF": "No saved GIFs yet",
        "表情與人物": "Smileys & People",
        "手勢與身體": "Gestures & Body",
        "愛心與符號": "Hearts & Symbols",
        "動物與自然": "Animals & Nature",
        "食物與飲料": "Food & Drink",
        "活動與物品": "Activities & Objects",
        "旅行與地點": "Travel & Places",
        // 資料夾管理
        "新增資料夾": "New Folder",
        "新增資料夾…": "New Folder…",
        "編輯資料夾": "Edit Folder",
        "編輯資料夾…": "Edit Folder…",
        "刪除資料夾": "Delete Folder",
        "刪除資料夾「%@」？": "Delete folder “%@”?",
        "聊天本身不會被刪除。": "The chats themselves won't be deleted.",
        "往上移": "Move Up",
        "往下移": "Move Down",
        "資料夾名稱": "Folder name",
        "自動包含的聊天類型": "Include chat types",
        "聯絡人": "Contacts",
        "非聯絡人": "Non-contacts",
        "群組": "Groups",
        "頻道": "Channels",
        "排除": "Exclude",
        "已靜音的": "Muted",
        "已讀的": "Read",
        "已封存的": "Archived",
        "手動加入的聊天（%d）": "Included chats (%d)",
        "加入聊天…": "Add Chats…",
        "請輸入名稱，並至少選一種類型或加入一個聊天。": "Enter a name and choose at least one chat type or add a chat.",
        "選擇聊天（已選 %d）": "Choose chats (%d selected)",
        "儲存": "Save",
        "介面大小": "Interface Size",
        "放大聊天列表、資料夾欄、名稱與時間等介面元素；訊息內文請用下方的「訊息文字大小」。":
            "Scales the chat list, folder bar, names and times. Use “Message Text Size” below for message text.",
    ]

    // MARK: 日本語
    static let ja: [String: String] = [
        // 一般
        "跟隨系統": "システムに従う",
        "一般": "一般",
        "App 鎖": "アプリロック",
        "語言": "言語",
        "介面語言": "表示言語",
        "切換後立即生效。": "切り替えるとすぐに反映されます。",
        "好": "OK",
        "取消": "キャンセル",
        "下一步": "次へ",
        "發生錯誤": "エラー",
        "未知錯誤": "不明なエラー",
        "Keychain 錯誤：%@（%d）": "キーチェーンエラー：%@（%d）",
        "連線中…": "接続中…",
        "立即鎖定": "今すぐロック",
        // ログイン
        "設定 Telegram API 金鑰": "Telegram API キーの設定",
        "到 my.telegram.org → API development tools 建立 App 後，\n把 api_id 與 api_hash 填在下面。只會存在這台 Mac 的 Keychain。":
            "my.telegram.org → API development tools でアプリを作成し、\napi_id と api_hash を下に入力してください。この Mac のキーチェーンにのみ保存されます。",
        "開啟 my.telegram.org": "my.telegram.org を開く",
        "api_id（數字）": "api_id（数字）",
        "api_hash（32 位英數字）": "api_hash（32 文字の英数字）",
        "格式不正確：api_id 應為數字，api_hash 應為 32 位英數字":
            "形式が正しくありません：api_id は数字、api_hash は 32 文字の英数字です",
        "儲存並繼續": "保存して続ける",
        "無法登入": "ログインできません",
        "輸入手機號碼": "電話番号を入力",
        "含國碼，例如 +886912345678。登入後會建立一個獨立的新授權，不影響其他裝置。":
            "国番号を含めて入力してください（例：+81901234567）。ログインすると独立した新しいセッションが作成され、他の端末には影響しません。",
        "輸入驗證碼": "認証コードを入力",
        "驗證碼已傳送到 %@ 的 Telegram（其他已登入的裝置）。":
            "認証コードを %@ でログイン中の他の端末の Telegram に送信しました。",
        "登入": "ログイン",
        "輸入兩步驟驗證密碼": "2 段階認証のパスワードを入力",
        "此帳號有設定雲端密碼。": "このアカウントにはクラウドパスワードが設定されています。",
        "提示：%@": "ヒント：%@",
        "密碼": "パスワード",
        "此手機號碼尚未註冊 Telegram，請先用官方 App 註冊。":
            "この電話番号は Telegram に登録されていません。公式アプリで先に登録してください。",
        "請改用手機號碼登入（QR 登入尚未實作）。": "電話番号でログインしてください（QR ログインは未対応です）。",
        "此帳號需要 Email 驗證，尚未實作。": "このアカウントはメール認証が必要ですが、未対応です。",
        "此帳號需要 Premium 才能登入，尚未實作。": "このアカウントは Premium が必要ですが、未対応です。",
        // メイン
        "全部": "すべて",
        "搜尋聊天": "チャットを検索",
        "登出此裝置": "この端末からログアウト",
        "選擇一個聊天開始傳訊息": "チャットを選択してメッセージを送信",
        "封存的聊天": "アーカイブ済みチャット",
        "%d 個聊天": "%d 件のチャット",
        "返回全部聊天": "すべてのチャットに戻る",
        "沒有封存的聊天": "アーカイブ済みのチャットはありません",
        "這個資料夾沒有聊天": "このフォルダにチャットはありません",
        // チャット
        "輸入訊息…": "メッセージを入力…",
        "回覆": "返信",
        "回覆 %@": "%@ に返信",
        "取消回覆": "返信をキャンセル",
        "複製文字": "テキストをコピー",
        "跳到原訊息": "元のメッセージへ移動",
        "搜尋": "検索",
        "退出這個頻道？": "このチャンネルを退出しますか？",
        "退出這個群組？": "このグループを退出しますか？",
        "%d 位管理員": "管理者 %d 人",
        "簡介": "説明",
        "公開連結": "公開リンク",
        "邀請連結": "招待リンク",
        "成員": "メンバー",
        "這個群組隱藏了成員列表。": "このグループはメンバー一覧を非表示にしています。",
        "搜尋成員": "メンバーを検索",
        "沒有可顯示的成員。": "表示できるメンバーがいません。",
        "找不到符合的成員。": "一致するメンバーが見つかりません。",
        "只顯示前 %d 位，請用搜尋找其他成員。": "最初の %d 人のみ表示しています。他のメンバーは検索してください。",
        "已刪除的帳號": "削除されたアカウント",
        "擁有者": "オーナー",
        "管理員": "管理者",
        "頻道資訊": "チャンネル情報",
        "群組資訊": "グループ情報",
        "播放": "再生",
        "暫停": "一時停止",
        "播放速度": "再生速度",
        "你": "あなた",
        "下載中…": "ダウンロード中…",
        "點一下開啟原圖": "クリックして元の画像を開く",
        "點一下播放": "クリックして再生",
        "傳送中": "送信中",
        "傳送失敗": "送信失敗",
        "已送出": "送信済み",
        "已讀": "既読",
        // プレビュー
        "🖼 圖片": "🖼 写真",
        "🎬 影片": "🎬 動画",
        "🎤 語音訊息": "🎤 ボイスメッセージ",
        "📹 影片訊息": "📹 ビデオメッセージ",
        "%@ 貼圖": "%@ スタンプ",
        "📍 位置": "📍 位置情報",
        "📞 通話": "📞 通話",
        "加入了群組": "がグループに参加しました",
        "透過連結加入群組": "が招待リンクで参加しました",
        "離開了群組": "がグループを退出しました",
        "置頂了一則訊息": "がメッセージをピン留めしました",
        "（不支援的訊息類型）": "（未対応のメッセージ）",
        // ロック画面
        "MyTG 已鎖定": "MyTG はロックされています",
        "輸入密碼解鎖": "パスコードを入力してロック解除",
        "使用 Touch ID": "Touch ID を使用",
        "密碼錯誤，再錯 %d 次將暫時停用": "パスコードが違います。あと %d 回間違えると一時的に使用できなくなります",
        "錯誤次數過多，請於 %d 秒後再試": "試行回数が多すぎます。%d 秒後にもう一度お試しください",
        "解鎖 MyTG": "MyTG のロックを解除",
        "輸入密碼": "パスコードを入力",
        // パスコード設定
        "4 位數字": "4 桁の数字",
        "6 位數字": "6 桁の数字",
        "8 位數字": "8 桁の数字",
        "不限長度": "長さ自由",
        "密碼類型": "パスコードの種類",
        "設定密碼": "パスコードを設定",
        "變更密碼": "パスコードを変更",
        "設定自動登出密碼": "ログアウト用パスコードを設定",
        "變更自動登出密碼": "ログアウト用パスコードを変更",
        "請先輸入主密碼": "先にメインのパスコードを入力してください",
        "請先輸入目前的密碼": "先に現在のパスコードを入力してください",
        "自動登出密碼（需與主密碼不同）": "ログアウト用パスコード（メインと別のもの）",
        "新密碼": "新しいパスコード",
        "輸入%@，任意長度，按 Enter 繼續": "%@を入力してください（長さ自由、Return で続行）",
        "輸入 %d 位數字%@": "%d 桁の%@を入力してください",
        "再輸入一次確認": "確認のためもう一度入力してください",
        "密碼錯誤": "パスコードが違います",
        "密碼格式不符": "パスコードの形式が正しくありません",
        "兩次輸入不一致，請重新設定": "入力が一致しません。もう一度設定してください",
        "請先設定主密碼": "先にメインのパスコードを設定してください",
        "自動登出密碼不能和主密碼相同": "ログアウト用パスコードはメインと同じにできません",
        "格式需與主密碼相同": "メインのパスコードと同じ形式にしてください",
        // 設定
        "啟用 App 鎖": "アプリロックを有効にする",
        "設定密碼…": "パスコードを設定…",
        "變更密碼…": "パスコードを変更…",
        "移除密碼": "パスコードを削除",
        "尚未設定密碼。設定後即可啟用 App 鎖。": "パスコードが未設定です。設定するとアプリロックを有効にできます。",
        "確定要移除密碼？": "パスコードを削除しますか？",
        "移除並停用 App 鎖": "削除してアプリロックを無効にする",
        "自動登出密碼": "ログアウト用パスコード",
        "已設定": "設定済み",
        "變更…": "変更…",
        "移除": "削除",
        "設定自動登出密碼…": "ログアウト用パスコードを設定…",
        "在鎖定畫面輸入這組密碼，畫面會像正常解鎖，但同時登出 MyTG 並刪除本機訊息資料，回到登入頁。只會登出這台 Mac 上的 MyTG，不影響手機或其他裝置。位數與主密碼相同。":
            "ロック画面でこのパスコードを入力すると、通常どおりロック解除されたように見えますが、同時に MyTG からログアウトしてこの Mac のメッセージデータを削除し、ログイン画面に戻ります。ログアウトするのはこの Mac の MyTG だけで、スマートフォンや他の端末には影響しません。桁数はメインのパスコードと同じです。",
        "自動鎖定": "自動ロック",
        "閒置時自動鎖定": "操作がないときに自動ロック",
        "閒置多久後鎖定": "ロックまでの時間",
        "怎樣算有在使用": "操作とみなすもの",
        "只算傳送訊息": "メッセージの送信のみ",
        "任何操作（鍵盤、滑鼠、捲動）": "すべての操作（キーボード、マウス、スクロール）",
        "超過設定時間沒有傳出訊息就會上鎖。關閉自動鎖定後，開啟 App 與按 ⌘L 仍會上鎖。":
            "設定した時間メッセージを送信しないとロックされます。自動ロックをオフにしても、起動時と ⌘L ではロックされます。",
        "超過設定時間沒有任何操作就會上鎖。關閉自動鎖定後，開啟 App 與按 ⌘L 仍會上鎖。":
            "設定した時間操作がないとロックされます。自動ロックをオフにしても、起動時と ⌘L ではロックされます。",
        "已關閉閒置自動鎖定。開啟 App 與按 ⌘L 仍會上鎖。": "自動ロックはオフです。起動時と ⌘L ではロックされます。",
        "5 分鐘": "5 分",
        "20 分鐘": "20 分",
        "1 小時": "1 時間",
        "2 小時": "2 時間",
        "4 小時": "4 時間",
        "1 週": "1 週間",
        "攝影機偵測": "カメラ検知",
        "偵測到兩個人以上時鎖定": "2 人以上を検知したらロック",
        "加強偵測（人臉＋上半身，抓得到側臉）": "強化検知（顔＋上半身、横顔も検知）",
        "攝影機權限已被拒絕": "カメラへのアクセスが拒否されています",
        "打開系統設定": "システム設定を開く",
        "目前偵測到": "現在の検知人数",
        "%d 人": "%d 人",
        "在本機用 Apple Vision 計算畫面中的人數，影像不存檔、不上傳。平常每秒分析 1 次，發現多人時加速確認，連續 1.5 秒都是兩人以上才鎖定。偵測期間攝影機綠燈會亮著；上鎖後會關閉攝影機。":
            "Apple Vision を使って端末内で人数を数えます。映像は保存もアップロードもしません。通常は 1 秒に 1 回分析し、複数人を検知すると確認を速め、2 人以上が 1.5 秒続いたときだけロックします。検知中はカメラのランプが点灯し、ロック後はカメラをオフにします。",
        "解鎖": "ロック解除",
        "使用 Touch ID 解鎖": "Touch ID でロック解除",
        "這台 Mac 沒有可用的 Touch ID，只能用密碼解鎖。": "この Mac では Touch ID を使えません。パスコードでロック解除してください。",
        // 画像ビューア、保存済みメッセージ、文字サイズ
        "儲存的訊息": "保存済みメッセージ",
        "儲存圖片…": "画像を保存…",
        "用預覽程式開啟": "プレビューで開く",
        "關閉": "閉じる",
        "訊息文字大小": "メッセージの文字サイズ",
        "這是訊息文字的大小預覽。": "メッセージの文字サイズのプレビューです。",
        "恢復預設大小": "デフォルトに戻す",
        "也可以用 ⌘＋ / ⌘－ 調整，⌘0 恢復預設。": "⌘＋ / ⌘－ でも調整でき、⌘0 でデフォルトに戻ります。",
        "放大文字": "文字を大きく",
        "縮小文字": "文字を小さく",
        "實際大小": "実際のサイズ",
        // 過去のメッセージ、区切り線、添付、通知
        "載入更早的訊息": "以前のメッセージを読み込む",
        "今天": "今日",
        "昨天": "昨日",
        "未讀訊息": "未読メッセージ",
        "跳到最新訊息": "最新のメッセージへ移動",
        "附加圖片或檔案": "写真やファイルを添付",
        "加上說明…": "キャプションを追加…",
        "選擇要傳送的圖片或檔案": "送信する写真やファイルを選択",
        "放開以加入附件": "ドロップして添付",
        "你有一則新訊息": "新しいメッセージがあります",
        "新訊息": "新しいメッセージ",
        // 編集、削除
        "編輯": "編集",
        "刪除": "削除",
        "編輯訊息": "メッセージを編集",
        "取消編輯": "編集をキャンセル",
        "已編輯": "編集済み",
        "刪除訊息？": "メッセージを削除しますか？",
        "為所有人刪除": "全員に対して削除",
        "只為我刪除": "自分だけ削除",
        "這則訊息已經不能編輯了": "このメッセージはもう編集できません",
        "這則訊息不能刪除": "このメッセージは削除できません",
        // 下書き、入力中、オンライン状態
        "草稿：": "下書き：",
        "正在輸入…": "入力中…",
        "正在傳送照片…": "写真を送信中…",
        "正在傳送影片…": "動画を送信中…",
        "正在傳送檔案…": "ファイルを送信中…",
        "正在錄音…": "録音中…",
        "正在選貼圖…": "スタンプを選択中…",
        "%d 人正在輸入…": "%d 人が入力中…",
        "上線中": "オンライン",
        "最後上線 %@": "最終ログイン %@",
        "最近上線": "最近オンライン",
        "一週內上線": "1 週間以内にオンライン",
        "一個月內上線": "1 か月以内にオンライン",
        "很久以前上線": "しばらくオンラインなし",
        "機器人": "ボット",
        "%d 位成員": "%d 人のメンバー",
        "%d 位訂閱者": "%d 人の登録者",
        // ファイル
        "點一下開啟": "クリックして開く",
        "點一下下載並開啟": "クリックしてダウンロードして開く",
        // 右クリックメニュー、転送、プロフィール
        "拷貝文字": "テキストをコピー",
        "拷貝訊息連結": "メッセージのリンクをコピー",
        "置頂": "ピン留め",
        "取消置頂": "ピン留めを解除",
        "轉傳": "転送",
        "轉傳到…": "転送先…",
        "查看資訊": "情報を表示",
        "訊息": "メッセージ",
        "分享": "共有",
        "用戶名稱": "ユーザー名",
        "手機號碼": "電話番号",
        "個人簡介": "自己紹介",
        "共同群組（%d）": "共通のグループ（%d）",
        "拷貝": "コピー",
        "已拷貝 %@": "%@ をコピーしました",
        // チャット一覧の右クリックメニュー
        "在新視窗中開啟": "新しいウインドウで開く",
        "開啟通知": "通知をオン",
        "關閉通知": "通知をオフ",
        "8 小時": "8 時間",
        "2 天": "2 日",
        "永久": "ずっと",
        "標示為已讀": "既読にする",
        "標示為未讀": "未読にする",
        "預覽": "プレビュー",
        "封存": "アーカイブ",
        "取消封存": "アーカイブ解除",
        "加入到資料夾…": "フォルダに追加…",
        "清除聊天紀錄": "履歴を消去",
        "清除「%@」的聊天紀錄？": "「%@」の履歴を消去しますか？",
        "清除": "消去",
        "也為對方清除": "相手側も消去",
        "退出群組": "グループを退出",
        "退出頻道": "チャンネルを退出",
        "刪除聊天": "チャットを削除",
        "也為對方刪除": "相手側も削除",
        "確定要退出「%@」？": "「%@」を退出しますか？",
        "確定要刪除與「%@」的聊天？": "「%@」とのチャットを削除しますか？",
        "開啟聊天": "チャットを開く",
        "聊天": "チャット",
        // ピン留め、検索、外観
        "置頂訊息": "ピン留めメッセージ",
        "跳到置頂訊息": "ピン留めメッセージへ移動",
        "隱藏置頂訊息": "ピン留めメッセージを隠す",
        "在此聊天中搜尋": "このチャットを検索",
        "沒有結果": "結果なし",
        "較舊的結果": "前の結果",
        "較新的結果": "次の結果",
        "完成": "完了",
        "外觀": "外観",
        "淺色": "ライト",
        "深色": "ダーク",
        // 絵文字パネル
        "表情符號、貼圖、GIF": "絵文字・スタンプ・GIF",
        "表情符號": "絵文字",
        "貼圖": "スタンプ",
        "最近使用過": "最近使ったもの",
        "還沒有安裝任何貼圖": "スタンプはまだありません",
        "還沒有收藏任何 GIF": "保存した GIF はまだありません",
        "表情與人物": "スマイリーと人",
        "手勢與身體": "ジェスチャーと体",
        "愛心與符號": "ハートと記号",
        "動物與自然": "動物と自然",
        "食物與飲料": "食べ物と飲み物",
        "活動與物品": "アクティビティともの",
        "旅行與地點": "旅行と場所",
        // フォルダ管理
        "新增資料夾": "新規フォルダ",
        "新增資料夾…": "新規フォルダ…",
        "編輯資料夾": "フォルダを編集",
        "編輯資料夾…": "フォルダを編集…",
        "刪除資料夾": "フォルダを削除",
        "刪除資料夾「%@」？": "フォルダ「%@」を削除しますか？",
        "聊天本身不會被刪除。": "チャット自体は削除されません。",
        "往上移": "上へ移動",
        "往下移": "下へ移動",
        "資料夾名稱": "フォルダ名",
        "自動包含的聊天類型": "含めるチャットの種類",
        "聯絡人": "連絡先",
        "非聯絡人": "連絡先以外",
        "群組": "グループ",
        "頻道": "チャンネル",
        "排除": "除外",
        "已靜音的": "ミュート中",
        "已讀的": "既読",
        "已封存的": "アーカイブ済み",
        "手動加入的聊天（%d）": "追加したチャット（%d）",
        "加入聊天…": "チャットを追加…",
        "請輸入名稱，並至少選一種類型或加入一個聊天。": "名前を入力し、種類を 1 つ以上選ぶかチャットを追加してください。",
        "選擇聊天（已選 %d）": "チャットを選択（%d 件）",
        "儲存": "保存",
        "介面大小": "インターフェースのサイズ",
        "放大聊天列表、資料夾欄、名稱與時間等介面元素；訊息內文請用下方的「訊息文字大小」。":
            "チャット一覧、フォルダバー、名前や時刻などを拡大します。メッセージ本文は下の「メッセージの文字サイズ」で調整してください。",
    ]
}
