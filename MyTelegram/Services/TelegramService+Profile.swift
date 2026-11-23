import Foundation
import TDLibKit

/// 我的資料：改名字、簡介、用戶名稱、頭像
extension TelegramService {
    enum UsernameCheck: Equatable {
        case ok, invalid, occupied, purchasable, unavailable
    }

    /// 個人簡介上限：一般 70 字、Premium 140 字
    var bioLimit: Int { me?.isPremium == true ? 140 : 70 }

    func myBio() async -> String {
        guard let id = me?.id else { return "" }
        return await fullInfo(userId: id)?.bio?.text ?? ""
    }

    /// 回傳是否成功；失敗會顯示錯誤
    func setMyName(first: String, last: String) async -> Bool {
        do { _ = try await client.setName(firstName: first, lastName: last); return true }
        catch { report(error); return false }
    }

    func setMyBio(_ bio: String) async -> Bool {
        do { _ = try await client.setBio(bio: bio); return true }
        catch { report(error); return false }
    }

    /// 空字串 = 移除用戶名稱
    func setMyUsername(_ name: String) async -> Bool {
        do { _ = try await client.setUsername(username: name); return true }
        catch { report(error); return false }
    }

    func checkMyUsername(_ name: String) async -> UsernameCheck {
        guard let id = me?.id,
              let r = try? await client.checkChatUsername(chatId: id, username: name) else { return .invalid }
        switch r {
        case .checkChatUsernameResultOk: return .ok
        case .checkChatUsernameResultUsernameInvalid: return .invalid
        case .checkChatUsernameResultUsernameOccupied: return .occupied
        case .checkChatUsernameResultUsernamePurchasable: return .purchasable
        default: return .unavailable
        }
    }

    func setMyPhoto(_ url: URL) async {
        do {
            _ = try await client.setProfilePhoto(
                isPublic: false,
                photo: .inputChatPhotoStatic(InputChatPhotoStatic(photo: .inputFileLocal(InputFileLocal(path: url.path)))))
        } catch { report(error) }
    }

    func deleteMyPhoto() async {
        guard let id = me?.profilePhoto?.id else { return }
        do { _ = try await client.deleteProfilePhoto(profilePhotoId: id) }
        catch { report(error) }
    }

    /// 電話號碼顯示：台灣號碼 +886 987 559 771，其他直接 +號碼
    static func formatPhone(_ digits: String) -> String {
        guard !digits.isEmpty else { return "" }
        if digits.hasPrefix("886"), digits.count == 12 {
            let d = Array(digits)
            return "+886 \(String(d[3..<6])) \(String(d[6..<9])) \(String(d[9..<12]))"
        }
        return "+" + digits
    }
}
