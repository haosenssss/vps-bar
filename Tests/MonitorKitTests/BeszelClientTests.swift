import Foundation
import Testing
@testable import MonitorKit

/// Answers requests from a closure so the client runs its real URLSession code.
final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var respond: (URLRequest) -> (Int, String) = { _ in (500, "") }
    nonisolated(unsafe) static var log: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.respond(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private let systems = """
{"items":[
 {"id":"a1","name":"tokyo","status":"up","info":{"t":1,"u":13428000,"cpu":2.1,"mp":21.4,"dp":34.0,"v":"0.21.2"}},
 {"id":"b2","name":"paris","status":"down","info":{"u":2160000,"cpu":1,"mp":25,"dp":55,"v":"0.21.2"}},
 {"id":"c3","name":"new","status":"pending","info":{}}]}
"""

@Suite(.serialized) struct BeszelClientTests {
    private func client() -> BeszelClient {
        let configuration = BeszelClient.sessionConfiguration()
        configuration.protocolClasses = [StubProtocol.self]
        StubProtocol.log = []
        return BeszelClient(login: HubLogin(email: "me@example.com", password: "secret"), session: URLSession(configuration: configuration)) {
            URL(string: "http://127.0.0.1:1")!
        }
    }

    private func answer(tokenIsValid: @escaping () -> Bool = { true }) {
        StubProtocol.respond = { request in
            let path = request.url!.path, query = request.url!.query(percentEncoded: false) ?? ""
            StubProtocol.log.append(path)
            if path.hasSuffix("auth-with-password") { return (200, #"{"token":"t","record":{}}"#) }
            guard request.value(forHTTPHeaderField: "Authorization") == "t", tokenIsValid() else { return (401, "{}") }
            if path.contains("/systems/") { return (200, systems) }
            if path.contains("/system_details/") { return (200, #"{"items":[{"id":"a1","os_name":"Ubuntu 24.04.4 LTS"}]}"#) }
            if path.contains("/alerts/") { return (200, #"{"items":[{"system":"b2"}]}"#) }
            if query.contains("'a1'") {
                return (200, #"{"items":[{"created":"2026-12-13 11:24:53.077Z","stats":{"cpu":2.1,"mp":21.4,"dp":34,"b":[800000,1200000],"mem":[2062295040,495185920,1181564928,0],"d":19.5,"du":6.5}}]}"#)
            }
            // A host that sent no traffic has no "b" field.
            if query.contains("'b2'") { return (200, #"{"items":[{"created":"2026-12-13 10:00:00.000Z","stats":{"cpu":1,"mp":25,"dp":55}}]}"#) }
            return (200, #"{"items":[]}"#)
        }
    }

    @Test func readsHosts() async throws {
        answer()
        let hosts = try await client().hosts()
        #expect(hosts.map(\.name) == ["tokyo", "paris", "new"])
        #expect(hosts.map(\.status) == [.up, .down, .pending])
        #expect(hosts.map(\.hasTriggeredAlert) == [false, true, false])
        #expect(hosts[0].uptime == 13_428_000)
        #expect(hosts[0].latest?.sent == 800_000 && hosts[0].latest?.received == 1_200_000)
        #expect(hosts[1].latest?.received == 0)
        #expect(hosts[2].latest == nil)
        #expect(hosts[0].os == "Ubuntu 24.04.4 LTS" && hosts[1].os == nil)
        let details = try #require(hosts[0].details)
        #expect(details.memoryUsed == 495_185_920 && details.memoryTotal == 2_062_295_040)
        #expect(details.diskUsed == 6.5 * 1_073_741_824 && details.diskTotal == 19.5 * 1_073_741_824)
        #expect(abs(hosts[0].latest!.date.timeIntervalSince1970 - 1_797_161_093.077) < 0.01)
    }

    @Test func expiredTokenLogsInAgainOnce() async throws {
        nonisolated(unsafe) var valid = true
        answer { valid }
        let client = client()
        _ = try await client.hosts()
        valid = false
        StubProtocol.log = []
        await #expect(throws: HubError.self) { try await client.hosts() }
        #expect(StubProtocol.log.filter { $0.hasSuffix("auth-with-password") }.count == 1)
        valid = true
        #expect(try await client.hosts().count == 3)
    }

    @Test func serverErrorIsNotAnEmptyList() async {
        StubProtocol.respond = { $0.url!.path.hasSuffix("auth-with-password") ? (200, #"{"token":"t"}"#) : (502, "bad gateway") }
        await #expect(throws: HubError.self) { try await client().hosts() }
    }

    @Test func addsOnlyTheMissingLatencyChecks() async throws {
        nonisolated(unsafe) var added: [String] = []
        let existing = Carrier.allCases.map { #"{"id":"m","system":"a1","target":"\#($0.target)"}"# } + [#"{"id":"m","system":"b2","target":"\#(Carrier.telecom.target)"}"#]
        StubProtocol.respond = { request in
            let path = request.url!.path
            if path.hasSuffix("auth-with-password") { return (200, #"{"token":"t"}"#) }
            if request.httpMethod == "POST" { added.append(path); return (200, "{}") }
            return (200, #"{"items":[\#(existing.joined(separator: ","))]}"#)
        }
        try await client().watchLatency(hostIDs: ["a1", "b2"])
        #expect(added == Array(repeating: "/api/collections/network_monitors/records", count: 2))
    }

    @Test func readsLatencyPerCarrier() async throws {
        StubProtocol.respond = { request in
            let path = request.url!.path
            if path.hasSuffix("auth-with-password") { return (200, #"{"token":"t"}"#) }
            if path.contains("/network_monitors/") {
                return (200, #"{"items":[{"id":"m1","system":"a1","target":"\#(Carrier.mobile.target)"},{"id":"m2","system":"a1","target":"example.com"}]}"#)
            }
            return (200, #"{"items":[{"monitor":"m1","created":1797161093077,"total_count":2,"success_count":1,"res_sum":84000},{"monitor":"m2","created":1797161093077,"total_count":2}]}"#)
        }
        let probes = try await client().latency(hostID: "a1")
        #expect(probes == [.mobile: [Probe(date: Date(timeIntervalSince1970: 1_797_161_093.077), total: 2, answered: 1, milliseconds: 84)]])
    }

    @Test func readsTheLiveFeed() async throws {
        let topic = BeszelClient.liveTopic("a1")
        #expect(topic == "rt_metrics?options=%7B%22query%22%3A%7B%22system%22%3A%22a1%22%7D%7D")
        nonisolated(unsafe) var subscribed = false
        StubProtocol.respond = { request in
            let path = request.url!.path
            if path.hasSuffix("auth-with-password") { return (200, #"{"token":"t"}"#) }
            if request.httpMethod == "POST" { subscribed = request.value(forHTTPHeaderField: "Authorization") == "t"; return (204, "") }
            return (200, "id:c1\nevent:PB_CONNECT\ndata:{\"clientId\":\"c1\"}\n\nid:c1\nevent:\(topic)\ndata:{\"stats\":{\"cpu\":7,\"mp\":1,\"dp\":2,\"b\":[5,6]},\"info\":{}}\n\nevent:other\ndata:{}\n\n")
        }
        let readings = Readings()
        try await client().watch(hostIDs: ["a1"]) { await readings.add($0, $1) }
        #expect(subscribed)
        #expect(await readings.list == ["a1 7.0 5.0"])
    }

    private actor Readings {
        var list: [String] = []
        func add(_ id: String, _ reading: Reading) { list.append("\(id) \(reading.sample.cpu) \(reading.sample.sent)") }
    }

    @Test func showsAThresholdOnlyWhenAllHostsShareIt() async throws {
        StubProtocol.respond = { request in
            if request.url!.path.hasSuffix("auth-with-password") { return (200, #"{"token":"t"}"#) }
            return (200, #"{"items":[{"name":"CPU","value":90},{"name":"CPU","value":90},{"name":"Disk","value":80},{"name":"Disk","value":85},{"name":"Status","value":0}]}"#)
        }
        #expect(try await client().thresholds() == [.cpu: 90])
    }

    @Test func backupUsesTheAdminAccountAndReplacesALeftover() async throws {
        nonisolated(unsafe) var steps: [String] = []
        StubProtocol.respond = { request in
            let path = request.url!.path
            if path.contains("auth-with-password") { return (200, path.contains("_superusers") ? #"{"token":"admin"}"# : #"{"token":"t"}"#) }
            guard request.value(forHTTPHeaderField: "Authorization") == "admin" else { return (403, "{}") }
            steps.append("\(request.httpMethod!) \(path)")
            return request.httpMethod == "DELETE" ? (400, "{}") : (204, "")
        }
        try await client().createBackup()
        #expect(steps == ["DELETE /api/backups/vps-bar.zip", "POST /api/backups"])
    }

    @Test func ignoresTheSystemProxy() {
        #expect(BeszelClient.sessionConfiguration().connectionProxyDictionary?.isEmpty == true)
    }
}
