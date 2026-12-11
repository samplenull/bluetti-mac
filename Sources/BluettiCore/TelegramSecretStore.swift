import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Local, owner-only configuration. Not encrypted; never put it in the repository.
public struct TelegramSecretStore {
    public struct Record: Codable, Equatable {
        public let telegramBotToken: String?
        public init(telegramBotToken: String?) { self.telegramBotToken = telegramBotToken }
    }

    public enum StorageError: LocalizedError {
        case unsafeFile, unreadable, unwritable
        public var errorDescription: String? {
            switch self {
            case .unsafeFile: return "secrets.json must be a regular file owned by you, with permissions 0600."
            case .unreadable: return "Could not read secrets.json. Check the local configuration."
            case .unwritable: return "Could not save secrets.json. Check the Application Support folder."
            }
        }
    }

    public let url: URL
    public init(url: URL) { self.url = url }

    /// nil means no configuration exists. An empty record intentionally prevents
    /// reimporting credentials from an older Keychain item.
    public func read() throws -> Record? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw StorageError.unreadable
        }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG),
              info.st_uid == getuid(), (info.st_mode & 0o777) == 0o600 else {
            throw StorageError.unsafeFile
        }
        do {
            return try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
        } catch {
            throw StorageError.unreadable
        }
    }

    /// Only call the legacy reader when no local configuration has been created.
    /// A failed migration must not create an empty record or discard the old token.
    public func loadOrMigrate(_ legacy: () throws -> String?) throws -> Record {
        if let record = try read() { return record }
        let record = Record(telegramBotToken: try legacy())
        try write(record)
        return record
    }

    public func write(_ record: Record) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        let temporary = parent.appendingPathComponent(".secrets-\(UUID().uuidString)", isDirectory: true)
        let file = temporary.appendingPathComponent("secrets.json")
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: temporary, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
            defer { try? fm.removeItem(at: temporary) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(record)
            guard fm.createFile(atPath: file.path, contents: data,
                                attributes: [.posixPermissions: 0o600]) else {
                throw StorageError.unwritable
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            // Atomic replacement on the same filesystem. The temporary directory
            // is private and the resulting file is already owner-only.
            guard rename(file.path, url.path) == 0 else { throw StorageError.unwritable }
        } catch {
            throw StorageError.unwritable
        }
    }
}
