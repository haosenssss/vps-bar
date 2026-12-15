import Foundation

public struct HubLogin: Sendable {
    let email: String
    let password: String

    public init(email: String, password: String) {
        self.email = email
        self.password = password
    }
}

enum HubError: Error, Equatable {
    case badResponse(status: Int)
    case tunnelFailed(String)
    /// Already worded for the user, for example the reason a server script gave.
    case message(String)
}

protocol HubReading: Sendable {
    func hosts() async throws -> [MonitoredHost]
    func history(hostID: String, range: TimeRange) async throws -> [Sample]
    /// The last hour.
    func latency(hostID: String) async throws -> [Carrier: [Probe]]
    /// Reports every second until the caller is cancelled.
    func watch(hostIDs: [String], onReading: @escaping @Sendable (String, Reading) async -> Void) async throws
}

actor BeszelClient: HubReading {
    /// Packing a large history takes a while.
    private static let adminTimeout: TimeInterval = 120

    private let login: HubLogin
    private let session: URLSession
    /// Asked before every request because the tunnel can come back on another port.
    private let baseURL: @Sendable () async throws -> URL
    private var token: String?
    private var ownID: String?

    init(login: HubLogin, session: URLSession = URLSession(configuration: sessionConfiguration()), baseURL: @escaping @Sendable () async throws -> URL) {
        self.login = login
        self.session = session
        self.baseURL = baseURL
    }

    /// The hub is always on 127.0.0.1, so a system-wide proxy must not see these requests.
    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.timeoutIntervalForRequest = 10
        return configuration
    }

    func hosts() async throws -> [MonitoredHost] {
        let systems: [SystemRecord] = try await list("systems", ["sort": "name", "perPage": "500", "fields": "id,name,status,info.u"])
        let alerts: [AlertRecord] = try await list("alerts", ["filter": "triggered=true", "perPage": "500", "fields": "system"])
        let alerting = Set(alerts.map(\.system))
        let details: [DetailsRecord] = try await list("system_details", ["perPage": "500", "fields": "id,os_name"])
        let names = Dictionary(details.map { ($0.id, $0.os_name) }) { $1 }
        return try await withThrowingTaskGroup(of: (Int, MonitoredHost).self) { group in
            for (index, system) in systems.enumerated() {
                group.addTask {
                    (index, system.host(try await self.latest(of: system), hasTriggeredAlert: alerting.contains(system.id), os: names[system.id] ?? nil))
                }
            }
            var hosts: [(Int, MonitoredHost)] = []
            for try await host in group { hosts.append(host) }
            return hosts.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func history(hostID: String, range: TimeRange) async throws -> [Sample] {
        let since = Date.now.addingTimeInterval(-range.length).formatted(StatsRecord.dateStyle)
        let records: [StatsRecord] = try await list("system_stats", [
            "filter": "system='\(hostID)' && type='\(range.recordType)' && created>='\(since)'", "sort": "created", "perPage": "500",
            "fields": StatsRecord.fields,
        ])
        return try records.map { $0.stats.sample(at: try $0.date()) }
    }

    func latency(hostID: String) async throws -> [Carrier: [Probe]] {
        let monitors = try await monitors("system='\(hostID)'")
        let since = Int(Date.now.addingTimeInterval(-3600).timeIntervalSince1970 * 1000)
        let records: [ProbeRecord] = try await list("network_monitor_stats", [
            "filter": "system='\(hostID)' && type='1m' && created>=\(since)", "perPage": "500", "fields": "monitor,created,total_count,success_count,res_sum",
        ])
        let carriers = Dictionary(monitors.compactMap { monitor in Carrier.allCases.first { $0.target == monitor.target }.map { (monitor.id, $0) } }) { $1 }
        return Dictionary(grouping: records.filter { carriers[$0.monitor] != nil }) { carriers[$0.monitor]! }.mapValues { $0.map(\.probe) }
    }

    func monitors(_ filter: String = "") async throws -> [MonitorRecord] {
        try await list("network_monitors", ["filter": filter, "perPage": "500", "fields": "id,system,target"])
    }

    static func liveTopic(_ hostID: String) -> String {
        let options = #"{"query":{"system":"\#(hostID)"}}"#
        return "rt_metrics?options=\(options.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)"
    }

    func watch(hostIDs: [String], onReading: @escaping @Sendable (String, Reading) async -> Void) async throws {
        struct Connection: Decodable { let clientId: String }
        struct Message: Decodable { let stats: StatsRecord.Stats }
        struct Subscription: Encodable { let clientId: String; let subscriptions: [String] }
        struct Nothing: Decodable {}
        let topics = Dictionary(uniqueKeysWithValues: hostIDs.map { (Self.liveTopic($0), $0) })
        let (bytes, response) = try await session.bytes(for: URLRequest(url: try await baseURL().appending(path: "api/realtime")))
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else { throw HubError.badResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0) }
        var event = ""
        for try await line in bytes.lines {
            if line.hasPrefix("event:") { event = String(line.dropFirst(6)) }
            guard line.hasPrefix("data:") else { continue }
            let data = Data(line.dropFirst(5).utf8)
            if event == "PB_CONNECT" {
                let connection = try JSONDecoder().decode(Connection.self, from: data)
                let body = try JSONEncoder().encode(Subscription(clientId: connection.clientId, subscriptions: Array(topics.keys)))
                let _: Nothing = try await call("POST", "api/realtime", body: body)
            } else if let hostID = topics[event] {
                await onReading(hostID, try JSONDecoder().decode(Message.self, from: data).stats.reading(at: .now))
            }
        }
    }

    private func latest(of system: SystemRecord) async throws -> Reading? {
        // 1m records are deleted after an hour, so a host that is down may only have the longer averages.
        let type = system.status == MonitoredHost.Status.up.rawValue ? " && type='1m'" : ""
        let records: [StatsRecord] = try await list("system_stats", [
            "filter": "system='\(system.id)'\(type)", "sort": "-created", "perPage": "1", "fields": StatsRecord.allFields,
        ])
        return try records.first.map { $0.stats.reading(at: try $0.date()) }
    }

    func list<Record: Decodable>(_ collection: String, _ query: [String: String]) async throws -> [Record] {
        let page: Page<Record> = try await call("GET", "api/collections/\(collection)/records", query: query.merging(["skipTotal": "1"]) { $1 })
        return page.items
    }

    func call<Response: Decodable>(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil, asAdmin: Bool = false) async throws -> Response {
        var request = URLRequest(url: try await baseURL().appending(path: path).appending(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) }))
        request.httpMethod = method
        request.httpBody = body
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if asAdmin {
            request.timeoutInterval = Self.adminTimeout
            return try await send(request, token: try await authenticate(in: "_superusers").token)
        }
        let usedToken = token
        do {
            return try await send(request, token: try await usedToken.orElse(logIn))
        } catch HubError.badResponse(status: 401) where usedToken != nil {
            // Another request may already have replaced the expired token.
            return try await send(request, token: token == usedToken ? try await logIn() : try await token.orElse(logIn))
        }
    }

    private func logIn() async throws -> String {
        let response = try await authenticate(in: "users")
        token = response.token
        ownID = response.record?.id
        return response.token
    }

    /// The hub has two accounts with the same login: one for monitoring, one for managing the hub itself.
    private func authenticate(in collection: String) async throws -> TokenResponse {
        var request = URLRequest(url: try await baseURL().appending(path: "api/collections/\(collection)/auth-with-password"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["identity": login.email, "password": login.password])
        return try await send(request)
    }

    func userID() async throws -> String {
        if ownID == nil { _ = try await logIn() }
        guard let ownID else { throw HubError.message("The hub did not say who is logged in") }
        return ownID
    }

    private func send<Response: Decodable>(_ request: URLRequest, token: String? = nil) async throws -> Response {
        var request = request
        if let token { request.setValue(token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw HubError.badResponse(status: status) }
        // A deleted record is answered with an empty body.
        return try JSONDecoder().decode(Response.self, from: data.isEmpty ? Data("{}".utf8) : data)
    }
}

private extension Optional where Wrapped == String {
    func orElse(_ make: () async throws -> String) async throws -> String {
        if let self { return self }
        return try await make()
    }
}

private struct TokenResponse: Decodable {
    struct Record: Decodable { let id: String? }
    let token: String
    let record: Record?
}
private struct Page<Record: Decodable>: Decodable { let items: [Record] }
private struct AlertRecord: Decodable { let system: String }
private struct DetailsRecord: Decodable { let id: String; let os_name: String? }
struct MonitorRecord: Decodable { let id: String; let system: String; let target: String }

private struct ProbeRecord: Decodable {
    let monitor: String
    /// In milliseconds.
    let created: Double
    let total_count: Int
    let success_count: Int?
    /// In microseconds.
    let res_sum: Double?

    var probe: Probe { Probe(date: Date(timeIntervalSince1970: created / 1000), total: total_count, answered: success_count ?? 0, milliseconds: (res_sum ?? 0) / 1000) }
}

private struct SystemRecord: Decodable, Sendable {
    struct Info: Decodable, Sendable { let u: Double? }
    let id: String
    let name: String
    let status: String
    let info: Info?

    func host(_ latest: Reading?, hasTriggeredAlert: Bool, os: String?) -> MonitoredHost {
        MonitoredHost(
            id: id, name: name, status: MonitoredHost.Status(rawValue: status) ?? .pending, uptime: info?.u ?? 0, latest: latest?.sample,
            hasTriggeredAlert: hasTriggeredAlert, details: latest?.details, os: os)
    }
}

private struct StatsRecord: Decodable {
    struct Stats: Decodable {
        private static let gigabyte = 1_073_741_824.0

        let cpu: Double?
        let mp: Double?
        let dp: Double?
        /// [sent, received] in bytes per second, left out when both are zero.
        let b: [Double]?
        /// [total, used, cache, ZFS cache] in bytes.
        let mem: [Double]?
        /// Total and used in gigabytes.
        let d: Double?
        let du: Double?

        func sample(at date: Date) -> Sample {
            Sample(date: date, cpu: cpu ?? 0, memory: mp ?? 0, disk: dp ?? 0, sent: Self.item(0, of: b), received: Self.item(1, of: b))
        }

        func reading(at date: Date) -> Reading {
            Reading(sample: sample(at: date), details: Details(
                memoryUsed: Self.item(1, of: mem), memoryTotal: Self.item(0, of: mem), diskUsed: (du ?? 0) * Self.gigabyte, diskTotal: (d ?? 0) * Self.gigabyte))
        }

        private static func item(_ index: Int, of list: [Double]?) -> Double {
            guard let list, list.indices.contains(index) else { return 0 }
            return list[index]
        }
    }

    static let fields = "created,stats.cpu,stats.mp,stats.dp,stats.b"
    static let allFields = fields + ",stats.mem,stats.d,stats.du"
    static let dateStyle = Date.ISO8601FormatStyle(dateTimeSeparator: .space, includingFractionalSeconds: true)

    let created: String
    let stats: Stats

    func date() throws -> Date { try Self.dateStyle.parse(created) }
}
