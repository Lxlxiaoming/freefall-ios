import Foundation

@main
struct CompatibilityChecks {
    static func main() async throws {
        for (major, minor, cryptex, inProcess) in [
            (18, 5, false, false), (26, 3, false, false), (26, 4, true, false),
            (26, 5, true, false), (26, 6, true, false), (27, 0, true, true)
        ] {
            let support = AutomationSupport(version: .init(majorVersion: major, minorVersion: minor, patchVersion: 1))
            let layout = DeveloperDiskImage.Layout(for: support)
            precondition(support.usesInProcess == inProcess)
            precondition(support.usesRemotePairingFile == (cryptex && !inProcess))
            precondition(layout.files.count == (cryptex ? 5 : 3))
            print("PASS \(support.versionLabel) · \(layout.rawValue) · \(inProcess ? "in-process" : "WDA")")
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
        let sample: [String: Any] = ["identifier": "fixture", "public_key": Data([1]), "private_key": Data([2])]
        for format in [PropertyListSerialization.PropertyListFormat.xml, .binary] {
            let bytes = try PropertyListSerialization.data(fromPropertyList: sample, format: format, options: 0)
            precondition(RemotePairingRecord.accepts(bytes))
        }
        let other = try PropertyListSerialization.data(fromPropertyList: ["HostID": "fixture"], format: .xml, options: 0)
        precondition(!RemotePairingRecord.accepts(other))
        precondition(!RemotePairingRecord.accepts(Data()))
        print("PASS remote pairing plist format checks (synthetic records)")

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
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
}
