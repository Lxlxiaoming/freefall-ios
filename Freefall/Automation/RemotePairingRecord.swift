import Foundation

/// Only a format check. The launcher and the device verify trust when they connect.
enum RemotePairingRecord {
    static let sizeLimit = 1_048_576

    static func accepts(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= sizeLimit,
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let record = object as? [String: Any],
              let id = record["identifier"] as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return ["public_key", "private_key"].allSatisfy { name in
            if let bytes = record[name] as? Data { return !bytes.isEmpty }
            if let bytes = record[name] as? [UInt8] { return !bytes.isEmpty }
            return false
        }
    }
}
