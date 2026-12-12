import AppKit
import Foundation
import LocalAuthentication

/// 自動上鎖的閒置時間選項
enum AutoLockTimeout: Int, CaseIterable, Identifiable {
    case fiveMinutes = 300
    case twentyMinutes = 1200
    case oneHour = 3600
    case twoHours = 7200
    case fourHours = 14400
    case oneWeek = 604_800

    static let `default`: AutoLockTimeout = .oneHour

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var label: String {
        switch self {
        case .fiveMinutes: return L("5 分鐘")
        case .twentyMinutes: return L("20 分鐘")
        case .oneHour: return L("1 小時")
        case .twoHours: return L("2 小時")
        case .fourHours: return L("4 小時")
        case .oneWeek: return L("1 週")
        }
    }
}

/// 什麼行為算「有在使用」→ 重新計時
enum IdleActivityMode: String, CaseIterable, Identifiable {
    /// 只有傳出訊息才算
    case sendOnly
    /// App 內任何鍵盤、滑鼠點擊、捲動都算
    case anyInput

    static let `default`: IdleActivityMode = .sendOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sendOnly: return L("只算傳送訊息")
        case .anyInput: return L("任何操作（鍵盤、滑鼠、捲動）")
        }
    }
}

/// App 鎖：閒置一段時間（預設 1 小時）自動上鎖，
/// 解鎖可用 Touch ID 或自訂密碼。
@MainActor
final class AppLockManager: ObservableObject {
    /// 總開關：false = 整個 App 鎖功能先關閉（不上鎖、不開鏡頭、不監聽輸入、設定頁隱藏）。
    /// 已存的密碼、臉孔資料與設定都保留，改回 true 重新編譯就恢復。
    static let featureEnabled = false

    @Published private(set) var isLocked = false {
        didSet {
            updateCameraGuard()
            if !isLocked { stopFaceUnlock(); lockedByCrowd = false }
        }
    }

    // MARK: 臉部解鎖（自願開啟；照片可能騙過）

    /// 開啟臉部解鎖（需先登錄臉孔）
    @Published var faceUnlockEnabled: Bool {
        didSet { defaults.set(faceUnlockEnabled, forKey: Keys.faceUnlock) }
    }
    /// 已登錄臉孔
    @Published private(set) var faceEnrolled = FaceTemplateStore.isEnrolled
    /// 嚴格度：門檻 = 登錄樣本平均距離 × 這個倍數（越小越嚴格）
    @Published var faceStrictness: Double {
        didSet { defaults.set(faceStrictness, forKey: Keys.faceStrictness) }
    }
    /// 鎖定畫面顯示的辨識狀態
    @Published private(set) var faceStatus: String?
    /// 正在設定頁登錄臉孔：暫停多人偵測，避免兩個鏡頭工作搶相機
    @Published var enrollingFace = false {
        didSet { updateCameraGuard() }
    }
    /// 因為偵測到兩人以上而上鎖：這種情況不允許臉部自動解鎖
    private var lockedByCrowd = false
    private let faceRecognizer = FaceRecognizer()
    /// 正在跳的 Touch ID（臉部先認出時取消它）
    private var biometricContext: LAContext?

    var faceThreshold: Float { FaceTemplateStore.baseline * Float(faceStrictness) }
    @Published private(set) var passcodeKind: PasscodeKind?
    /// 是否設定了「自動登出密碼」：在鎖定畫面輸入它會看似正常解鎖，但同時登出 Telegram
    @Published private(set) var hasDuressPasscode = false
    /// 輸入自動登出密碼時呼叫（由 App 接到 TelegramService.logOut）
    var onDuress: (() async -> Void)?
    @Published private(set) var cooldownUntil: Date?

    /// 是否啟用 App 鎖（必須先設定密碼）
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            if isEnabled { noteActivity() }
            updateCameraGuard()
        }
    }

    /// 攝影機偵測到 ≥ 2 個人時自動上鎖（預設關閉）
    @Published private(set) var cameraGuardEnabled: Bool {
        didSet {
            defaults.set(cameraGuardEnabled, forKey: Keys.cameraGuard)
            updateCameraGuard()
        }
    }
    /// 加強偵測：人臉＋上半身（預設開啟）；關閉則只偵測人臉，最省效能
    @Published var cameraEnhanced: Bool {
        didSet {
            defaults.set(cameraEnhanced, forKey: Keys.cameraEnhanced)
            cameraGuard.detectBodies = cameraEnhanced
        }
    }
    @Published private(set) var cameraPermission = CameraGuard.permission
    /// 攝影機目前看到幾張臉（偵測中才有值）
    @Published private(set) var detectedFaces: Int?

    /// 允許 Touch ID 解鎖（密碼永遠可作為備援）
    @Published var useBiometrics: Bool {
        didSet { defaults.set(useBiometrics, forKey: Keys.biometrics) }
    }

    /// 是否閒置自動上鎖（預設開啟）；關閉後仍會在開 App 時與 ⌘L 上鎖
    @Published var autoLockEnabled: Bool {
        didSet {
            defaults.set(autoLockEnabled, forKey: Keys.autoLock)
            noteActivity()
        }
    }

    /// 閒置多久自動上鎖，預設 1 小時
    @Published var timeout: AutoLockTimeout {
        didSet {
            defaults.set(timeout.rawValue, forKey: Keys.timeout)
            noteActivity()
        }
    }

    /// 什麼行為算有在使用，預設只算傳送訊息
    @Published var activityMode: IdleActivityMode {
        didSet {
            defaults.set(activityMode.rawValue, forKey: Keys.activityMode)
            noteActivity()
        }
    }

    static let maxAttemptsBeforeCooldown = 5

    private let defaults = UserDefaults.standard
    private var lastActivity = Date()
    private var failedAttempts = 0
    private var timer: Timer?
    private var inputMonitor: Any?
    private let cameraGuard = CameraGuard()
    /// 解鎖後幾秒內不因攝影機偵測再次上鎖
    private var cameraGraceUntil = Date.distantPast

    private enum Keys {
        static let cameraGuard = "applock.cameraGuard"
        static let cameraGuardInterval = "applock.cameraGuardInterval"
        static let cameraEnhanced = "applock.cameraEnhanced"
        static let enabled = "applock.enabled"
        static let biometrics = "applock.biometrics"
        static let autoLock = "applock.autoLock"
        static let timeout = "applock.timeoutSeconds"
        static let activityMode = "applock.activityMode"
        static let faceUnlock = "applock.faceUnlock"
        static let faceStrictness = "applock.faceStrictness"
    }

    init() {
        let kind = PasscodeStore.kind(.main)
        passcodeKind = kind
        // 自動登出密碼必須跟主密碼同類型，否則從長度就看得出差別
        if let k = kind, PasscodeStore.kind(.duress) == k {
            hasDuressPasscode = true
        } else {
            PasscodeStore.remove(.duress)
        }
        isEnabled = Self.featureEnabled && kind != nil && defaults.bool(forKey: Keys.enabled)
        useBiometrics = defaults.object(forKey: Keys.biometrics) as? Bool ?? true
        autoLockEnabled = defaults.object(forKey: Keys.autoLock) as? Bool ?? true
        timeout = AutoLockTimeout(rawValue: defaults.integer(forKey: Keys.timeout)) ?? .default
        activityMode = IdleActivityMode(rawValue: defaults.string(forKey: Keys.activityMode) ?? "")
            ?? .default
        cameraGuardEnabled = defaults.bool(forKey: Keys.cameraGuard)
        cameraEnhanced = defaults.object(forKey: Keys.cameraEnhanced) as? Bool ?? true
        faceUnlockEnabled = defaults.bool(forKey: Keys.faceUnlock) && FaceTemplateStore.isEnrolled
        faceStrictness = defaults.object(forKey: Keys.faceStrictness) as? Double ?? 1.3
        cameraGuard.detectBodies = cameraEnhanced

        // 啟用中 → 每次開 App 都先上鎖
        isLocked = isEnabled
        // 功能關閉：不啟動計時、輸入監聽、鏡頭
        guard Self.featureEnabled else { return }
        startTimer()
        startInputMonitor()

        cameraGuard.onFaceCount = { [weak self] n in self?.detectedFaces = n }
        cameraGuard.onMultipleFaces = { [weak self] in
            guard let self, self.isEnabled, !self.isLocked, Date() >= self.cameraGraceUntil else { return }
            self.lockedByCrowd = true
            self.isLocked = true
        }
        faceRecognizer.onStatus = { [weak self] s in self?.faceStatus = s }
        faceRecognizer.onMatch = { [weak self] in
            guard let self, self.isLocked, !self.lockedByCrowd else { return }
            self.biometricContext?.invalidate() // 收掉正在跳的 Touch ID 視窗
            self.didUnlock()
        }
        // 切到背景就關鏡頭（臉部解鎖與多人偵測都停）
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopFaceUnlock()
                self?.updateCameraGuard()
            }
        }
        // 回到前景才恢復多人偵測
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCameraGuard() }
        }
        // 隱藏設定：兩次拍照的間隔秒數（defaults write com.friday.MyTelegram applock.cameraGuardInterval -float 60）
        let interval = defaults.double(forKey: Keys.cameraGuardInterval)
        if interval >= 1 { cameraGuard.idleInterval = interval }
        updateCameraGuard()
    }

    // MARK: - Camera guard

    /// 開關攝影機偵測；第一次開啟會跳出 macOS 的攝影機權限詢問
    func setCameraGuard(_ on: Bool) async {
        guard on else { cameraGuardEnabled = false; return }
        if CameraGuard.permission == .notDetermined {
            _ = await CameraGuard.requestPermission()
        }
        cameraPermission = CameraGuard.permission
        cameraGuardEnabled = cameraPermission == .granted
    }

    /// 只有「App 鎖啟用 + 偵測開啟 + 未上鎖 + 有權限 + Foldlock 在前景」時才拍照偵測。
    /// Foldlock 不在前景時畫面上沒有東西需要防偷看，鏡頭不開（鏡頭使用中會讓 WindowServer 多吃約 40% CPU）
    private func updateCameraGuard() {
        cameraPermission = CameraGuard.permission
        if isEnabled, cameraGuardEnabled, !isLocked, !enrollingFace, cameraPermission == .granted,
           NSApplication.shared.isActive {
            cameraGuard.start()
        } else {
            cameraGuard.stop()
            detectedFaces = nil
        }
    }

    /// 剩餘幾秒會自動上鎖（給設定頁顯示用）；不會自動上鎖時為 nil
    var secondsUntilAutoLock: TimeInterval? {
        guard isEnabled, autoLockEnabled, !isLocked else { return nil }
        return max(0, timeout.seconds - Date().timeIntervalSince(lastActivity))
    }

    var hasPasscode: Bool { passcodeKind != nil }

    /// 這台 Mac 是否有可用的 Touch ID
    var biometricsAvailable: Bool {
        var err: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    var canUseBiometrics: Bool { useBiometrics && biometricsAvailable }

    // MARK: - Activity / timer

    /// 傳出訊息時呼叫，重新計時
    func noteActivity() {
        lastActivity = Date()
    }

    func lockNow() {
        guard isEnabled, hasPasscode else { return }
        isLocked = true
    }

    private func startTimer() {
        timer?.invalidate()
        // 用實際時間比對，Mac 睡眠期間也算在閒置時間內
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIdle() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func checkIdle() {
        guard isEnabled, autoLockEnabled, !isLocked else { return }
        if Date().timeIntervalSince(lastActivity) >= timeout.seconds {
            isLocked = true
        }
    }

    /// 「任何操作」模式：監看 App 內的鍵盤、滑鼠、捲動事件（只在 App 在前景時收得到）
    private func startInputMonitor() {
        let mask: NSEvent.EventTypeMask = [
            .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
        ]
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated {
                // 鎖定中的輸入（例如打密碼）不算活動
                if let self, self.activityMode == .anyInput, !self.isLocked {
                    self.lastActivity = Date()
                }
            }
            return event
        }
    }

    // MARK: - Unlock

    enum UnlockResult: Equatable {
        case success
        /// 輸入的是自動登出密碼：已解鎖並開始登出
        case duress
        case wrong(remaining: Int)
        case coolingDown(until: Date)
    }

    func unlock(with code: String) -> UnlockResult {
        if let until = cooldownUntil, until > Date() {
            return .coolingDown(until: until)
        }
        if PasscodeStore.verify(code) {
            didUnlock()
            return .success
        }
        if hasDuressPasscode, PasscodeStore.verify(code, slot: .duress) {
            // 先登出（TDLib 會刪除本機資料）再解鎖，畫面直接回到登入頁，外人看起來像正常解鎖
            let handler = onDuress
            Task {
                await handler?()
                didUnlock()
            }
            return .duress
        }
        failedAttempts += 1
        stopFaceUnlock() // 輸錯過密碼後不再自動用臉解鎖
        if failedAttempts >= Self.maxAttemptsBeforeCooldown {
            // 每多一輪錯誤，冷卻時間加倍：30s, 60s, 120s…（上限 1 小時）
            let rounds = failedAttempts / Self.maxAttemptsBeforeCooldown
            let seconds = min(30.0 * pow(2.0, Double(rounds - 1)), 3600)
            let until = Date().addingTimeInterval(seconds)
            cooldownUntil = until
            return .coolingDown(until: until)
        }
        return .wrong(remaining: Self.maxAttemptsBeforeCooldown - failedAttempts % Self.maxAttemptsBeforeCooldown)
    }

    /// 正在等 Touch ID（多個視窗都有鎖定畫面時，只跳一次）
    private var biometricInFlight = false

    /// 自動跳 Touch ID：只有「已上鎖＋App 在前景＋沒有正在問」時才問。
    /// App 在背景時上鎖不會跳系統視窗，等使用者切回 Foldlock 才問。
    func promptBiometricsIfNeeded() async {
        guard isLocked, canUseBiometrics, !biometricInFlight, NSApp.isActive else { return }
        await unlockWithBiometrics()
    }

    func unlockWithBiometrics() async {
        guard canUseBiometrics, !biometricInFlight else { return }
        biometricInFlight = true
        defer { biometricInFlight = false }
        let ctx = LAContext()
        biometricContext = ctx
        defer { biometricContext = nil }
        ctx.localizedFallbackTitle = L("輸入密碼")
        do {
            let ok = try await ctx.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: L("解鎖 Foldlock")
            )
            if ok { didUnlock() }
        } catch {
            // 使用者取消或失敗 → 留在鎖定畫面改用密碼
        }
    }

    /// 鎖定畫面出現、App 切回前景時呼叫：條件都符合才開鏡頭比對
    func startFaceUnlockIfNeeded() {
        guard isLocked, faceUnlockEnabled, faceEnrolled, !lockedByCrowd, failedAttempts == 0,
              NSApp.isActive, CameraGuard.permission == .granted, FaceTemplateStore.baseline > 0 else { return }
        faceRecognizer.start(threshold: faceThreshold)
    }

    func stopFaceUnlock() {
        faceRecognizer.stop()
    }

    /// 設定頁登錄完成或刪除後更新狀態
    func refreshFaceEnrollment() {
        faceEnrolled = FaceTemplateStore.isEnrolled
        if !faceEnrolled { faceUnlockEnabled = false }
    }

    private func didUnlock() {
        failedAttempts = 0
        cooldownUntil = nil
        cameraGraceUntil = Date().addingTimeInterval(5)
        isLocked = false
        noteActivity()
    }

    // MARK: - Passcode management

    func setPasscode(_ code: String, kind: PasscodeKind) throws {
        precondition(kind.isValid(code))
        try PasscodeStore.save(code, kind: kind)
        // 主密碼類型改變，或新主密碼剛好等於自動登出密碼 → 自動登出密碼作廢
        if hasDuressPasscode, kind != passcodeKind || PasscodeStore.verify(code, slot: .duress) {
            removeDuressPasscode()
        }
        passcodeKind = kind
        isEnabled = true
    }

    func verifyCurrent(_ code: String) -> Bool {
        PasscodeStore.verify(code)
    }

    func removePasscode() {
        PasscodeStore.remove()
        removeDuressPasscode()
        passcodeKind = nil
        isEnabled = false
        isLocked = false
    }

    // MARK: - Duress (auto-logout) passcode

    enum DuressError: LocalizedError {
        case noMainPasscode, sameAsMain, invalidFormat
        var errorDescription: String? {
            switch self {
            case .noMainPasscode: return L("請先設定主密碼")
            case .sameAsMain: return L("自動登出密碼不能和主密碼相同")
            case .invalidFormat: return L("格式需與主密碼相同")
            }
        }
    }

    /// 自動登出密碼固定使用主密碼的類型（位數相同）
    func setDuressPasscode(_ code: String) throws {
        guard let kind = passcodeKind else { throw DuressError.noMainPasscode }
        guard kind.isValid(code) else { throw DuressError.invalidFormat }
        guard !PasscodeStore.verify(code) else { throw DuressError.sameAsMain }
        try PasscodeStore.save(code, kind: kind, slot: .duress)
        hasDuressPasscode = true
    }

    func removeDuressPasscode() {
        PasscodeStore.remove(.duress)
        hasDuressPasscode = false
    }
}
