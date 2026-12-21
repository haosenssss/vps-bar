import Foundation
import Testing
@testable import MonitorKit

@Test func findsEveryNameInTheConfig() {
    let config = """
    # Host commented
      Host paris www
        HostName 192.0.2.1
    host=tokyo
    Host *
      User root
    Host *.example.com box
    HostName not-a-host
    Host tokyo
    """
    #expect(SSH.names(inConfig: config) == ["paris", "www", "tokyo", "box", "*", "*.example.com"])
    #expect(SSH.names(inConfig: "").isEmpty)
}

@Test func readsTypedServers() {
    func server(_ address: String, port: String = "22", name: String = "oslo") -> String? {
        NewServer(name: name, address: address, port: port).map { "\($0.hostname) \($0.port)" }
    }
    #expect(server("203.0.113.10") == "203.0.113.10 22")
    #expect(server("203.0.113.10", port: "2222") == "203.0.113.10 2222")
    #expect(server("vps.example.com") == "vps.example.com 22")
    #expect(server("2001:db8::1", port: "2222") == "2001:db8::1 2222")
    for bad in ["", "-oProxyCommand=x", "a b", "host:", "host:2222", ":22", "a;b", "a\nb"] { #expect(server(bad) == nil, "\(bad)") }
    for bad in ["", "0", "-1", "99999", "22 ", "ssh", "22\nUser x"] { #expect(server("203.0.113.10", port: bad) == nil, "\(bad)") }
    for bad in ["", "-x", "a b", "a/b", "../x", "a\nHost b"] { #expect(server("203.0.113.10", name: bad) == nil, "\(bad)") }
}

@Test func scriptValuesCannotBreakOutOfTheirQuotes() async throws {
    let value = "a'b $(touch /tmp/x) `id` \"\\ \n end"
    let result = try await Command.run("/bin/bash", ["-s"], input: "V=\(SSH.quoted(value))\nprintf %s \"$V\"")
    #expect(result.output == value)
}

@Test func commandSurvivesEarlyExitAndLargeOutput() async throws {
    let big = String(repeating: "x", count: 1_000_000)
    let early = try await Command.run("/bin/bash", ["-c", "echo no >&2; exit 3"], input: big)
    #expect(early.status == 3 && early.errors == "no")
    let echoed = try await Command.run("/bin/cat", [], input: big)
    #expect(echoed.output.count == big.count)
}

@Test(.timeLimit(.minutes(1))) func manyCommandsAllReportTheirEnd() async throws {
    for _ in 0..<20 {
        try await withThrowingTaskGroup(of: Int32.self) { group in
            for code in 0..<10 { group.addTask { try await Command.run("/bin/sh", ["-c", "exit \(code)"]).status } }
            let sum = try await group.reduce(0, +)
            #expect(sum == 45)
        }
    }
}

@Test func telegramTokenIsCheckedBeforeItIsSent() async {
    for token in ["", "abc", "123:a/../b", "123:abc?x=1"] {
        await #expect(throws: HubError.self) { try await Telegram.address(botToken: token) }
    }
}

@Test func removingAServerForgetsOnlyWhatTheAppAdded() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let dir = folder.path(percentEncoded: false), knownHosts = "\(dir)/known_hosts"
    _ = try await Command.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", "\(dir)/host"])
    let hostKey = try String(contentsOfFile: "\(dir)/host.pub", encoding: .utf8).split(separator: " ").prefix(2).joined(separator: " ")
    func added(_ name: String, _ hostname: String, _ port: String) -> String {
        "\nHost \(name)\n  HostName \(hostname)\n  Port \(port)\n  User root\n  IdentityFile \(dir)/\(name)_ed25519\n  IdentitiesOnly yes\n"
    }
    let byHand = "UserKnownHostsFile \(knownHosts)\nHost paris\n  HostName 192.0.2.1\n  User root\n  ServerAliveInterval 30\n"
    let box = "Host box\n  HostName 203.0.113.30\n"
    let config = byHand + added("oslo", "203.0.113.10", "22") + added("Tokyo", "VPS.example.com", "2222") + added("PORTland", "203.0.113.30", "22") + "\n" + box
    try config.write(toFile: "\(dir)/config", atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: "\(dir)/config")
    try ["192.0.2.1", "203.0.113.10", "[vps.example.com]:2222", "203.0.113.30"].map { "\($0) \(hostKey)\n" }.joined().write(toFile: knownHosts, atomically: true, encoding: .utf8)
    let ssh = SSH(configFile: "\(dir)/config")
    func knows(_ host: String) async throws -> Bool { try await Command.run("/usr/bin/ssh-keygen", ["-F", host, "-f", knownHosts]).status == 0 }

    try await ssh.forget("paris")
    try await ssh.forget("nowhere")
    #expect(try String(contentsOfFile: "\(dir)/config", encoding: .utf8) == config, "entries written by hand stay")
    #expect(try await knows("192.0.2.1"))

    try await ssh.forget("oslo")
    try await ssh.forget("Tokyo")
    try await ssh.forget("PORTland")
    #expect(try String(contentsOfFile: "\(dir)/config", encoding: .utf8) == byHand + "\n" + box)
    #expect(try FileManager.default.attributesOfItem(atPath: "\(dir)/config")[.posixPermissions] as? Int == 0o600)
    #expect(try await !knows("203.0.113.10"))
    #expect(try await !knows("[vps.example.com]:2222"))
    #expect(try await knows("203.0.113.30"), "box still needs it")
    #expect(try await knows("192.0.2.1"))
}
