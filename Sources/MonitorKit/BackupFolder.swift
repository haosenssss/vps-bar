import Foundation

/// Copies of the hub on this Mac. They hold its keys and the Telegram token, so only this user may open the folder.
struct BackupFolder: Sendable {
    struct Backup: Sendable {
        let file: URL
        let date: Date
    }

    private static let interval: TimeInterval = 86_400
    private static let kept = 7
    private static let suffix = ".tar.gz"
    private static let nameStyle = Date.ISO8601FormatStyle(timeSeparator: .omitted)

    var url = URL.applicationSupportDirectory.appending(path: "VPS Bar/Backups")

    private var backups: [Backup] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasSuffix(Self.suffix) }.compactMap { name in
            (try? Self.nameStyle.parse(String(name.dropLast(Self.suffix.count)))).map { Backup(file: url.appending(path: name), date: $0) }
        }.sorted { $0.date < $1.date }
    }

    var latest: Backup? { backups.last }

    func isDue(at now: Date = .now) -> Bool { latest.map { now.timeIntervalSince($0.date) >= Self.interval } ?? true }

    /// `write` fills a temporary file that only counts as a backup once it is complete.
    func add(date: Date = .now, _ write: @Sendable (URL) async throws -> Void) async throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let partial = url.appending(path: "partial")
        defer { try? FileManager.default.removeItem(at: partial) }
        try await write(partial)
        try FileManager.default.moveItem(at: partial, to: url.appending(path: Self.nameStyle.format(date) + Self.suffix))
        for old in backups.dropLast(Self.kept) { try FileManager.default.removeItem(at: old.file) }
    }
}
