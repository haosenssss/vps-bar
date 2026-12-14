import Foundation
import Testing
@testable import MonitorKit

struct BackupFolderTests {
    private let folder = BackupFolder(url: FileManager.default.temporaryDirectory.appending(path: "backup test \(UUID().uuidString)"))
    private let start = Date(timeIntervalSince1970: 1_797_161_093)

    private func names() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.url.path(percentEncoded: false)).sorted() }

    @Test func keepsTheLastSevenAndOnlyForThisUser() async throws {
        defer { try? FileManager.default.removeItem(at: folder.url) }
        #expect(folder.latest == nil && folder.isDue(at: start))
        for day in 0..<9 {
            try await folder.add(date: start.addingTimeInterval(Double(day) * 86_400)) { try Data("\(day)".utf8).write(to: $0) }
        }
        #expect(try names().count == 7)
        let latest = try #require(folder.latest)
        #expect(try String(contentsOf: latest.file, encoding: .utf8) == "8")
        #expect(latest.date == start.addingTimeInterval(8 * 86_400))
        #expect(!folder.isDue(at: latest.date.addingTimeInterval(3600)) && folder.isDue(at: latest.date.addingTimeInterval(86_400)))
        let attributes = try FileManager.default.attributesOfItem(atPath: folder.url.path(percentEncoded: false))
        #expect(attributes[.posixPermissions] as? Int == 0o700)
    }

    @Test func aFailedBackupKeepsTheLastGoodOne() async throws {
        defer { try? FileManager.default.removeItem(at: folder.url) }
        try await folder.add(date: start) { try Data("good".utf8).write(to: $0) }
        await #expect(throws: HubError.message("cut off")) {
            try await folder.add { file in
                try Data("half".utf8).write(to: file)
                throw HubError.message("cut off")
            }
        }
        #expect(try names().count == 1)
        #expect(folder.latest?.date == start)
    }
}
