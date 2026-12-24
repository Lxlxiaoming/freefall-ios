import Foundation
import Darwin

/// Only a format check. The launcher and the device verify trust when they connect.
enum RemotePairingRecord {
    static let sizeLimit = 1_048_576

    static func inbox(in documents: URL) -> URL {
        documents.appendingPathComponent("Freefall-RPPairing.plist", isDirectory: false)
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
        init(_ description: String, _ error: Error? = nil) {
            // Never put a private URL, a device identifier or file contents on the screen.
            if let error {
                let ns = error as NSError
                message = "\(description)（\(ns.domain) \(ns.code)）"
            } else {
                message = description
            }
        }
    }

    static func accepts(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= sizeLimit,
              let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let record = object as? [String: Any],
              let id = record["identifier"] as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return ["public_key", "private_key"].allSatisfy { (record[$0] as? Data)?.count == 32 }
    }

    // Only the explicit import button reads the fixed file in the app's Documents folder.
    // Read the open file itself, without relying on optional file-provider metadata.
    static func readLocal(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw Failure("请选择本地文件。") }
        let fd = url.withUnsafeFileSystemRepresentation { path -> Int32 in
            guard let path else { return -1 }
            return Darwin.open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        }
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT { throw Failure("未找到文件。请确认文件已保存在这台 iPhone 上。") }
            throw Failure("打开配对文件失败", NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw Failure("所选项目不是普通文稿。")
        }
        guard info.st_size > 0, info.st_size <= Int64(sizeLimit) else {
            throw Failure("配对文件为空或超过 1 MB。")
        }
        let bytes: Data
        do { bytes = try handle.read(upToCount: sizeLimit + 1) ?? Data() }
        catch { throw Failure("读取配对文件失败", error) }
        guard bytes.count == Int(info.st_size), accepts(bytes) else {
            throw Failure("文件格式不符。请使用 Remote pairing 导出的 plist，不能使用 Lockdown 记录。")
        }
        return bytes
    }

    static func readSelection(_ url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: [], error: &coordinationError) { local in
            result = Result { try readLocal(local) }
        }
        guard let result else { throw Failure("无法从文件提供方取回文稿，请改用直接导入。", coordinationError) }
        return try result.get()
    }

    static func store(_ bytes: Data, at destination: URL) throws {
        guard accepts(bytes) else { throw Failure("配对记录格式不符。") }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else {
            throw Failure("本机已有配对记录，未覆盖。")
        }
        var folder = destination.deletingLastPathComponent()
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { throw Failure("创建本机配对目录失败", error) }
        #if os(iOS)
        do {
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try folder.setResourceValues(attributes)
        } catch { throw Failure("无法将配对目录排除在备份之外，未保存", error) }
        #endif
        let temp = folder.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        do {
            #if os(iOS)
            try bytes.write(to: temp, options: [.completeFileProtection, .withoutOverwriting])
            #else
            try bytes.write(to: temp, options: .withoutOverwriting)
            #endif
        } catch { throw Failure("写入本机配对记录失败", error) }
        guard (try? readLocal(temp)) == bytes else { throw Failure("写入后校验失败，未导入。") }
        do { try fm.moveItem(at: temp, to: destination) }
        catch { throw Failure("保存配对记录失败，未覆盖旧记录", error) }
        guard (try? readLocal(destination)) == bytes else { throw Failure("无法读回保存的记录，请解锁手机后重试。") }
    }
}
