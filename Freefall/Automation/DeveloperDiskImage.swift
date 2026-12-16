import Foundation

/// Downloads the Developer Disk Image used to enable on-device automation.
/// Mirrors the files published in doronz88/DeveloperDiskImage (Personalized).
enum DeveloperDiskImage {
    struct Problem: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static var imageKind: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        // iOS 27 uses the cryptex DDI layout; earlier versions use the classic personalized image.
        if v.majorVersion >= 27 { return "Xcode_iOS_DDI_Cryptex" }
        return "Xcode_iOS_DDI_Personalized"
    }

    static var fileNames: [String] {
        if imageKind == "Xcode_iOS_DDI_Cryptex" {
            return ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache",
                    "Image.dmg.cryptex_info", "Image.dmg.root_hash"]
        }
        return ["BuildManifest.plist", "Image.dmg", "Image.dmg.trustcache"]
    }

    static var baseURL: URL {
        URL(string: "https://raw.githubusercontent.com/doronz88/DeveloperDiskImage/main/PersonalizedImages/\(imageKind)")!
    }

    static func ensure(in dir: URL, progress: @escaping @Sendable (String) -> Void) async throws -> URL {
        let fm = FileManager.default
        let marker = dir.appendingPathComponent("Image.dmg")
        let manifest = dir.appendingPathComponent("BuildManifest.plist")
        if fm.fileExists(atPath: marker.path), fm.fileExists(atPath: manifest.path) {
            return dir
        }
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for name in fileNames {
            progress("下载 DDI：\(name)")
            let url = baseURL.appendingPathComponent(name)
            var req = URLRequest(url: url)
            req.timeoutInterval = 120
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else {
                throw Problem(message: "下载 \(name) 失败（HTTP \((resp as? HTTPURLResponse)?.statusCode ?? -1)）")
            }
            try data.write(to: dir.appendingPathComponent(name), options: .atomic)
        }
        return dir
    }
}
