import AppKit
import Combine
import SwiftUI

struct LockScreen: View {
    @EnvironmentObject private var lock: AppLockManager
    @State private var code = ""
    @State private var message: String?
    @State private var shake = 0
    @State private var now = Date()

    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var coolingDown: Bool {
        if let until = lock.cooldownUntil { return until > now }
        return false
    }

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.fill")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(L("Foldlock 已鎖定")).font(.title2.bold())

            if let kind = lock.passcodeKind {
                Text(L("輸入密碼解鎖")).foregroundStyle(.secondary)
                PasscodeField(kind: kind, code: $code, disabled: coolingDown, onSubmit: attempt)
                    .modifier(Shake(animatableData: CGFloat(shake)))
            }

            Group {
                if coolingDown, let until = lock.cooldownUntil {
                    Text(L("錯誤次數過多，請於 %d 秒後再試", Int(until.timeIntervalSince(now).rounded(.up))))
                        .foregroundStyle(.red)
                } else if let message {
                    Text(message).foregroundStyle(.red)
                } else {
                    Text(" ")
                }
            }
            .font(.callout)

            if let s = lock.faceStatus {
                Label(s, systemImage: "faceid").font(.callout).foregroundStyle(.secondary)
            }
            if lock.canUseBiometrics {
                Button {
                    Task { await lock.unlockWithBiometrics() }
                } label: {
                    Label(L("使用 Touch ID"), systemImage: "touchid")
                }
                .controlSize(.large)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .onReceive(tick) { now = $0 }
        .task {
            // 上鎖時 App 在前景才開始臉部辨識／自動跳 Touch ID；在背景就等使用者切回來
            lock.startFaceUnlockIfNeeded()
            await lock.promptBiometricsIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            lock.startFaceUnlockIfNeeded()
            Task { await lock.promptBiometricsIfNeeded() }
        }
    }

    private func attempt(_ input: String) {
        switch lock.unlock(with: input) {
        case .success, .duress:
            // 自動登出密碼的反應刻意和正常解鎖一模一樣
            message = nil
        case .wrong(let remaining):
            message = L("密碼錯誤，再錯 %d 次將暫時停用", remaining)
            fail()
        case .coolingDown:
            message = nil
            fail()
        }
    }

    private func fail() {
        withAnimation(.default) { shake += 1 }
        code = ""
    }
}

/// 輸錯時左右搖晃
struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 4), y: 0))
    }
}
