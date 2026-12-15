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
