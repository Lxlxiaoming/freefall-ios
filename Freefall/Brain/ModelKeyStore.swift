import Foundation
import Network
import Security

enum ModelKeyStore {
    private enum Failure: LocalizedError {
        case invalidAddress
        case keychain(OSStatus)

        var errorDescription: String? {
            switch self {
            case .invalidAddress: return "模型接口地址无效，请填写不含用户名和密码的 HTTP 或 HTTPS 地址。"
            case .keychain(let status): return "无法访问模型密钥，请解锁设备后重试（\(status)）。"
            }
        }
    }

    static func origin(_ baseURL: String) -> String? {
        let text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.contains("\\"), text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }

        let authority = text.dropFirst(scheme.count + 3).prefix { !"/?#".contains($0) }
        guard !authority.isEmpty, !authority.contains("@"), !authority.contains("%"),
              !authority.hasSuffix(":") else { return nil }

        let server: String
        if host.contains(":") {
            let ip = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            guard IPv6Address(ip) != nil else { return nil }
            server = "[\(ip)]"
        } else {
            guard host.count <= 253 else { return nil }
            for label in host.split(separator: ".", omittingEmptySubsequences: false) {
                guard (1...63).contains(label.count), !label.hasPrefix("-"), !label.hasSuffix("-"),
                      label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
            }
            if host.allSatisfy({ $0.isNumber || $0 == "." }), IPv4Address(host) == nil { return nil }
            server = host
        }

        let root = "\(scheme)://\(server)"
        guard let port = url.port else {
            return authority.contains(":") && !authority.hasSuffix("]") ? nil : root
        }
        guard (1...65535).contains(port) else { return nil }
        return port == (scheme == "https" ? 443 : 80) ? root : "\(root):\(port)"
    }

    private static func query(for baseURL: String) throws -> [String: Any] {
        guard let account = origin(baseURL) else { throw Failure.invalidAddress }
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "dev.freefall.ios.model-key",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false
        ]
    }

    static func load(for baseURL: String) throws -> String {
        var lookup = try query(for: baseURL)
        lookup[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &value)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
        guard let data = value as? Data, let key = String(data: data, encoding: .utf8) else {
            throw Failure.keychain(errSecDecode)
        }
        return key
    }

    static func save(_ key: String, for baseURL: String) throws {
        var lookup = try query(for: baseURL)
        if key.isEmpty {
            let status = SecItemDelete(lookup as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.keychain(status) }
            return
        }
        let values: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: Data(key.utf8)
        ]
        var status = SecItemUpdate(lookup as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            lookup.merge(values) { _, new in new }
            status = SecItemAdd(lookup as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.keychain(status) }
    }
}
