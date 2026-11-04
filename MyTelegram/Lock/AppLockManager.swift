import Foundation
import LocalAuthentication

/// App 鎖：一段時間（預設 5 分鐘）沒有「傳出訊息」就自動上鎖，
/// 解鎖可用 Touch ID 或自訂密碼。
@MainActor
final class AppLockManager: ObservableObject {
    @Published private(set) var isLocked = false
    @Published private(set) var passcodeKind: PasscodeKind?
    @Published private(set) var cooldownUntil: Date?

    /// 是否啟用 App 鎖（必須先設定密碼）
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Keys.enabled)
            if isEnabled { noteActivity() }
        }
    }

    /// 允許 Touch ID 解鎖（密碼永遠可作為備援）
    @Published var useBiometrics: Bool {
        didSet { defaults.set(useBiometrics, forKey: Keys.biometrics) }
    }

    /// 閒置多久自動上鎖（分鐘），預設 5
    @Published var timeoutMinutes: Int {
        didSet { defaults.set(timeoutMinutes, forKey: Keys.timeout) }
    }

    static let timeoutChoices = [1, 3, 5, 10, 15, 30, 60]
    static let maxAttemptsBeforeCooldown = 5

    private let defaults = UserDefaults.standard
    private var lastActivity = Date()
    private var failedAttempts = 0
    private var timer: Timer?

    private enum Keys {
        static let enabled = "applock.enabled"
        static let biometrics = "applock.biometrics"
        static let timeout = "applock.timeoutMinutes"
    }

    init() {
        let kind = PasscodeStore.currentKind
        passcodeKind = kind
        isEnabled = kind != nil && defaults.bool(forKey: Keys.enabled)
        useBiometrics = defaults.object(forKey: Keys.biometrics) as? Bool ?? true
        let t = defaults.integer(forKey: Keys.timeout)
        timeoutMinutes = t > 0 ? t : 5

        // 啟用中 → 每次開 App 都先上鎖
        isLocked = isEnabled
        startTimer()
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
        guard isEnabled, !isLocked else { return }
        if Date().timeIntervalSince(lastActivity) >= TimeInterval(timeoutMinutes * 60) {
            isLocked = true
        }
    }

    // MARK: - Unlock

    enum UnlockResult: Equatable {
        case success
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
        failedAttempts += 1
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

    func unlockWithBiometrics() async {
        guard canUseBiometrics else { return }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "輸入密碼"
        do {
            let ok = try await ctx.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: "解鎖 MyTelegram"
            )
            if ok { didUnlock() }
        } catch {
            // 使用者取消或失敗 → 留在鎖定畫面改用密碼
        }
    }

    private func didUnlock() {
        failedAttempts = 0
        cooldownUntil = nil
        isLocked = false
        noteActivity()
    }

    // MARK: - Passcode management

    func setPasscode(_ code: String, kind: PasscodeKind) throws {
        precondition(kind.isValid(code))
        try PasscodeStore.save(code, kind: kind)
        passcodeKind = kind
        isEnabled = true
    }

    func verifyCurrent(_ code: String) -> Bool {
        PasscodeStore.verify(code)
    }

    func removePasscode() {
        PasscodeStore.remove()
        passcodeKind = nil
        isEnabled = false
        isLocked = false
    }
}
