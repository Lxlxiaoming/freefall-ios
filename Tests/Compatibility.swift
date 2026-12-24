import Foundation

@main
struct CompatibilityChecks {
    static func main() async throws {
        SpeechTurnChecks.run()
        precondition(LocalCommand(" 返回主屏幕。") == .home)
        precondition(LocalCommand("回到桌面") == .home)
        for text in ["", "不要返回主屏幕", "返回主屏幕？", "先返回主屏幕然后打开微信", "怎么返回主屏幕"] {
            precondition(LocalCommand(text) == nil)
        }
        precondition(ModelKeyStore.origin("https://api.openai.com/v1") == "https://api.openai.com")
        precondition(ModelKeyStore.origin("https://api.openai.com@other.test/v1") == nil)
        precondition(ModelKeyStore.origin("http://localhost:8888/v1") == "http://localhost:8888")
        print("PASS exact local home command and API key endpoint isolation")
        for (major, minor, cryptex, onDevicePairing) in [
            (18, 5, false, false), (26, 3, false, false), (26, 4, true, false),
            (26, 5, true, false), (26, 6, true, false), (27, 0, true, true)
        ] {
            let support = AutomationSupport(version: .init(majorVersion: major, minorVersion: minor, patchVersion: 1))
            let layout = DeveloperDiskImage.Layout(for: support)
            precondition(support.supportsInProcess == cryptex)
            precondition(support.supportsOnDevicePairing == onDevicePairing)
            precondition(support.usesRemotePairingFile == (cryptex && !onDevicePairing))
            precondition(layout.files.count == (cryptex ? 5 : 3))
            print("PASS \(support.versionLabel) · \(layout.rawValue) · \(support.supportsInProcess ? "XCTest" : "WDA") · on-device pairing \(onDevicePairing)")
        }

        for body in [#"{"value":{"ready":true}}"#, #"{"status":0,"value":{"ready":true}}"#, #"{"ready":true}"#] {
            let value = try WDAClient.decode(Data(body.utf8), http: 200)
            precondition((value as? [String: Bool])?["ready"] == true)
        }
        let notReady = try WDAClient.decode(Data(#"{"value":{"ready":false}}"#.utf8), http: 200)
        precondition((notReady as? [String: Bool])?["ready"] == false)
        let screenshot = try WDAClient.decode(Data(#"{"value":"AQID"}"#.utf8), http: 200)
        precondition(screenshot as? String == "AQID")
        for (http, body, canFallback) in [
            (500, #"{"status":0,"value":{}}"#, false),
            (200, #"{"value":{"error":"timeout"}}"#, false),
            (404, #"{"value":{"error":"invalid session id"}}"#, false),
            (404, #"{"value":{"error":"unknown command"}}"#, true),
            (200, #"{"status":13,"value":{"message":"failed"}}"#, false),
            (200, "not-json", false)
        ] {
            do {
                _ = try WDAClient.decode(Data(body.utf8), http: http)
                fatalError("Unexpected WDA success")
            } catch WDError.unsupportedRoute(_) {
                precondition(canFallback)
            } catch {
                precondition(!canFallback)
            }
        }
        print("PASS WDA response formats, errors and tap fallback")
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try checkPairingDocuments(in: root)

        let target = DeveloperDiskImage.Layout.cryptex
        let old = try await DeveloperDiskImage.ensure(in: root, layout: .personalized) { print($0) }
        let current = try await DeveloperDiskImage.ensure(in: root, layout: target) { print($0) }
        precondition(current != old)
        try Data([0]).write(to: current.appendingPathComponent("Image.dmg.root_hash"))
        try fm.removeItem(at: current.appendingPathComponent("Image.dmg.cryptex_info"))
        let fixed = try await DeveloperDiskImage.ensure(in: root, layout: target) { print("repair", $0) }
        for (name, digest) in target.files {
            let bytes = try Data(contentsOf: fixed.appendingPathComponent(name))
            precondition(DeveloperDiskImage.valid(bytes, sha256: digest))
        }
        _ = try await DeveloperDiskImage.ensure(in: root, layout: target) { _ in fatalError("Unexpected redownload") }
        print("PASS DDI downloads, layout isolation, repair and cache reuse")
    }

    private static func checkPairingDocuments(in root: URL) throws {
        let fm = FileManager.default
        let documents = root.appendingPathComponent("Documents", isDirectory: true)
        try fm.createDirectory(at: documents, withIntermediateDirectories: true)
        let inbox = RemotePairingRecord.inbox(in: documents)
        precondition(inbox.path == documents.appendingPathComponent("Freefall-RPPairing.plist").path)

        func expectReadFailure(_ url: URL, _ reason: String) {
            do {
                _ = try RemotePairingRecord.readLocal(url)
                fatalError("Unexpectedly read \(reason)")
            } catch {}
        }
        expectReadFailure(inbox, "missing inbox")
        expectReadFailure(documents, "directory")

        let sample: [String: Any] = [
            "identifier": "fixture",
            "public_key": Data(repeating: 1, count: 32),
            "private_key": Data(repeating: 2, count: 32)
        ]
        let other = try PropertyListSerialization.data(fromPropertyList: ["HostID": "fixture"], format: .xml, options: 0)
        precondition(!RemotePairingRecord.accepts(other))
        precondition(!RemotePairingRecord.accepts(Data()))
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let bytes = try PropertyListSerialization.data(fromPropertyList: sample, format: format, options: 0)
            precondition(RemotePairingRecord.accepts(bytes))
            try bytes.write(to: inbox)
            let imported = try RemotePairingRecord.readLocal(inbox)
            precondition(imported == bytes)
            let selected = try RemotePairingRecord.readSelection(inbox)
            precondition(selected == bytes)
            let destination = root.appendingPathComponent("Private-\(format.rawValue)/FreefallPairing/record.plist")
            try RemotePairingRecord.store(imported, at: destination)
            let saved = try Data(contentsOf: destination)
            precondition(saved == bytes)

            var replacement = sample
            replacement["identifier"] = "another-fixture"
            let second = try PropertyListSerialization.data(fromPropertyList: replacement, format: format, options: 0)
            precondition(RemotePairingRecord.accepts(second))
            do {
                try RemotePairingRecord.store(second, at: destination)
                fatalError("Existing pairing record was overwritten")
            } catch {}
            let unchanged = try Data(contentsOf: destination)
            precondition(unchanged == bytes)

            try fm.removeItem(at: inbox)
            try fm.createSymbolicLink(at: inbox, withDestinationURL: destination)
            expectReadFailure(inbox, "symlink to a valid record")
            try fm.removeItem(at: inbox)
        }
        print("PASS remote pairing plist format checks (synthetic records)")

        var oversized = sample
        oversized["padding"] = Data(repeating: 0, count: RemotePairingRecord.sizeLimit)
        let large = try PropertyListSerialization.data(fromPropertyList: oversized, format: .binary, options: 0)
        for (bytes, reason) in [(Data(), "empty file"), (other, "USB record"),
                                (Data("not a plist".utf8), "malformed plist"), (large, "oversized record")] {
            try bytes.write(to: inbox)
            expectReadFailure(inbox, reason)
        }
        print("PASS Documents import, byte-for-byte storage, no overwrite and invalid inputs")
    }
}
