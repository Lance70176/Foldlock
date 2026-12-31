# Foldlock（原名 MyTG、MyTelegram）

自己開發的 macOS Telegram 客戶端：SwiftUI + [TDLibKit](https://github.com/Swiftgram/TDLibKit)（TDLib 1.8.69）。

## 畫面

![群組對話：資料夾分頁、圖片、回覆與表情回應](docs/screenshots/chat-light.png)

| 深色模式 | 機器人互動按鈕（泡泡排版、藍色主題） |
| --- | --- |
| ![深色模式](docs/screenshots/chat-dark.png) | ![機器人互動按鈕](docs/screenshots/bot-buttons.png) |

> 截圖為離線示範模式，聯絡人與對話皆為虛構。重新產生：`bash scripts/screenshots.sh`

## 目前功能（v0.1）

- 手機號碼 → 驗證碼 → 兩步驟密碼 登入
- 聊天列表（排序、置頂、未讀數、最後一則訊息、搜尋）
- 聊天室：載入歷史、即時收訊、傳送文字、自動標記已讀
- 登出（只登出 MyTelegram 這個裝置）
- **App 鎖**（設定位置：選單 MyTelegram → 設定…（⌘,）；⌘L 立即鎖定；開啟 App 時一定先上鎖）
  - 解鎖：Touch ID，或自訂密碼（4 位／6 位／8 位數字，或不限長度）
  - 閒置自動鎖定：可開關（預設開），時間可選 5 分鐘／20 分鐘／**1 小時（預設）**／2 小時／4 小時／1 週
  - 閒置的計算方式可選：只算傳送訊息（預設），或 App 內任何鍵盤／滑鼠／捲動
  - **自動登出密碼**：在鎖定畫面輸入它會像正常解鎖，但同時登出 MyTelegram 並刪除本機資料（只影響這個 session）
  - **攝影機偵測**（預設關）：鏡頭前出現 2 人以上，連續 1.5 秒就上鎖
    - Apple Vision 本機分析，影像不存檔不上傳；加強模式同時偵測上半身（抓得到側臉）
    - 平常每秒分析 1 次，疑似多人時加速確認；攝影機降到約 5 fps
    - 實測（M4）：每次分析約 2.7ms，每秒一次平均佔單核 0.6% CPU
  - 密碼只以 PBKDF2-SHA256（加鹽、10 萬次）雜湊存在 Keychain，不存明碼
  - 連續輸錯 5 次會暫停 30 秒，之後每輪加倍（上限 1 小時）

## 第一次設定

1. 到 <https://my.telegram.org> → **API development tools** 申請 `api_id` / `api_hash`
2. 二選一：
   - **在 App 內輸入**（建議）：第一次開啟會出現金鑰輸入畫面，存到該台 Mac 的 Keychain，不用重編
   - 編譯時寫入：`cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig` 填入兩個值（此檔不進 git）
3. 產生專案並開啟：

```bash
brew install xcodegen   # 已安裝可略過
xcodegen generate
open MyTelegram.xcodeproj
```

第一次編譯會從 TDLibFramework 下載約 300MB 的預編 binary，需要一點時間。

## 在筆電（MacBook）開發與安裝

第一次：

```bash
mkdir -p ~/projects/mac_app && cd ~/projects/mac_app
git clone git@github.com:Lance70176/Foldlock.git
cd Foldlock
bash scripts/install-local.sh
```

之後每次更新：

```bash
cd ~/projects/mac_app/Foldlock && git pull && bash scripts/install-local.sh
```

`install-local.sh` 在本機編 Release（arm64）→ 用鑰匙圈裡的 Apple Development 憑證簽章 →
裝到 `/Applications/Foldlock.app` 並開啟。改名前的 `MyTG.app`／`MyTelegram.app` 會先備份到 `~/.foldlock-backups/<名稱>-previous.app` 再移除（放隱藏資料夾，避免多份同 bundle id 的 App 被系統登記，造成通知圖示變空白）。
bundle id 仍是 `com.friday.MyTelegram`，所以登入資料、Keychain、攝影機權限、AppGate 保護都會沿用。

### 從 Mac mini 遠端裝到筆電（舊做法）

```bash
bash scripts/deploy-macbook.sh
```

在 mini 編好後 `rsync` 到 `macbook` 再安裝。筆電不在同一個網路時（Tailscale 走中繼）會非常慢。

## 與其他授權（例如 MyGhost 的 AI 助手）並存

- MyTelegram 登入時會建立**自己的新授權（session）**，資料存在
  `~/Library/Containers/com.friday.MyTelegram/Data/Library/Application Support/MyTelegram/`。
- 每個授權都會各自收到全部的新訊息，**不會互搶**。
- **不要**把其他程式的 session 檔拿來給 MyTelegram 用：同一個 auth key 被兩個程式同時使用，會觸發 `AUTH_KEY_DUPLICATED`，對方會被踢掉。
- 已讀狀態會同步到所有裝置。
- 不要在任何裝置按「終止其他所有工作階段」，否則 AI 助手也會被登出。

## 結構

```
MyTelegram/
  App/MyTelegramApp.swift        App 進入點、結束時關閉 TDLib
  Services/TelegramService.swift TDLib client、授權狀態機、聊天/訊息狀態
  Services/MessagePreview.swift  訊息內容 → 顯示文字
  Views/                         RootView / LoginView / MainView / ChatView
  Lock/AppLockManager.swift      閒置計時、上鎖／解鎖、Touch ID、錯誤冷卻
  Lock/PasscodeStore.swift       密碼雜湊與 Keychain 存取
  Lock/*View.swift               鎖定畫面、設定密碼、偏好設定頁
Config/                          api 金鑰設定（xcconfig）
project.yml                      xcodegen 專案定義
```

## 下一步可以做

- 頭像與圖片（`downloadFile` + `updateFile`）
- 往上捲動載入更早的訊息
- 回覆、編輯、刪除訊息、貼圖、檔案傳送
- 資料夾（`chatListFolder`）、封存聊天
- 通知（`UNUserNotificationCenter`）

## 授權注意

本專案只依賴 TDLib（Boost License），沒有使用 GPL 程式碼。
依 Telegram API 條款，App 名稱與圖示不可冒用官方 Telegram 品牌。
