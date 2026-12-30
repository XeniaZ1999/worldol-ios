import Foundation
import Security

/// 稳定设备号：首次启动生成 UUID（去横杠、转大写），存入 Keychain；
/// 重装应用 / 清缓存后仍保持不变，供激活门 window.ZWKS.devid() 使用。
enum Keychain {

    private static let service: String = {
        Bundle.main.bundleIdentifier ?? "com.worldol.h5"
    }()

    private static let account = "wol-devid"

    /// 读取（不存在则生成并落盘），返回 32 位大写十六进制设备号。
    static func devid() -> String {
        if let existing = read() {
            return existing
        }
        let raw = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let value = raw.uppercased()
        save(value)
        return value
    }

    private static func read() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    private static func save(_ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
    }
}
