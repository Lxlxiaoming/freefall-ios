import Foundation
import CryptoKit

/// Image selection follows native/launcher/src/ddi.rs. On-device pairing is a separate capability.
struct AutomationSupport {
    let version: OperatingSystemVersion
    static let current = Self(version: ProcessInfo.processInfo.operatingSystemVersion)
    var usesCryptex: Bool { (version.majorVersion, version.minorVersion) >= (26, 4) }
    // Importing a computer's record and opening an XCTest session are independent.
    var supportsOnDevicePairing: Bool { version.majorVersion >= 27 }
    var supportsInProcess: Bool { usesCryptex }
    var usesRemotePairingFile: Bool { usesCryptex && !supportsOnDevicePairing }
    var versionLabel: String { "iOS \(version.majorVersion).\(version.minorVersion)" }
}

enum DeveloperDiskImage {
    struct Problem: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // Keep the manifest, image, trust cache and (for Cryptex) both extra assets from one revision.
    static let revision = "d35005adb77a9912fcacda65873cd7f08fb72f7f"
    enum Layout: String {
        case cryptex = "Xcode_iOS_DDI_Cryptex"
        case personalized = "Xcode_iOS_DDI_Personalized"

        init(for support: AutomationSupport) {
            self = support.usesCryptex ? .cryptex : .personalized
        }

        var files: [(name: String, sha256: String)] {
            switch self {
            case .cryptex:
                return [
                    ("BuildManifest.plist", "82dfaea6380c3c4e4c9f2d367b0f8524d3ccf3669ad5ce7d4a4f84b9daed61cb"),
                    ("Image.dmg", "e4b0de4bdf85edaacd01da60813e19aace08c727acb4ceb0e5309c7a3d2d8cea"),
                    ("Image.dmg.trustcache", "d679b8aba65c3b38a0effb50c6e64865bcf83501bf614e212bd1343731b540ba"),
                    ("Image.dmg.cryptex_info", "d4cc2a0ac05e7df055e508a121188f046e0c811fb51df3196b47fa6d27631dfc"),
                    ("Image.dmg.root_hash", "757685da3dbc0d572682359ae9fb6ddcc53bf46f9af178359d55a03c6d40f500")
                ]
            case .personalized:
                return [
                    ("BuildManifest.plist", "9fee1f773fae2c81f313d4e04872a756d4cce2896354d6321e6d66fbb9b91816"),
                    ("Image.dmg", "90e3ceb3dfb331f1336a8825a033057ca9472ed7a327bb9aedf86caf734bc51e"),
                    ("Image.dmg.trustcache", "9a37d231c13a26745a40d5f786c57dc6b7ea9de4243fd196aba02cbd576370f5")
                ]
            }
        }
    }

    static func valid(_ data: Data, sha256: String) -> Bool {
        !data.isEmpty && SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }

    static func ensure(in root: URL, layout: Layout = Layout(for: .current),
                       progress: @escaping @Sendable (String) -> Void) async throws -> URL {
        let dir = root.appendingPathComponent(layout.rawValue).appendingPathComponent(revision)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let base = URL(string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/\(revision)/PersonalizedImages/\(layout.rawValue)")!
        for (name, digest) in layout.files {
            try Task.checkCancellation()
            let destination = dir.appendingPathComponent(name)
            if let saved = try? Data(contentsOf: destination, options: .mappedIfSafe),
               valid(saved, sha256: digest) { continue }
            progress("下载开发者镜像 · \(name)")
            var req = URLRequest(url: base.appendingPathComponent(name), cachePolicy: .reloadIgnoringLocalCacheData)
            req.timeoutInterval = 120
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                throw Problem(message: "下载 \(name) 失败（HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)）")
            }
            guard valid(data, sha256: digest) else {
                throw Problem(message: "\(name) 校验失败。请检查网络后重试。")
            }
            try data.write(to: destination, options: .atomic)
        }
        return dir
    }
}
