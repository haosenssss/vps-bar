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
        return try await withThrowingTaskGroup(of: (Int, MonitoredHost).self) { group in
            for (index, system) in systems.enumerated() {
                group.addTask {
                    (index, system.host(latest: try await self.latest(of: system), hasTriggeredAlert: alerting.contains(system.id)))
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
        return try records.map { try $0.sample() }
    }

    private func latest(of system: SystemRecord) async throws -> Sample? {
        // 1m records are deleted after an hour, so a host that is down may only have the longer averages.
        let type = system.status == MonitoredHost.Status.up.rawValue ? " && type='1m'" : ""
        let records: [StatsRecord] = try await list("system_stats", [
            "filter": "system='\(system.id)'\(type)", "sort": "-created", "perPage": "1", "fields": StatsRecord.fields,
        ])
        return try records.first?.sample()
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

private struct SystemRecord: Decodable, Sendable {
    struct Info: Decodable, Sendable { let u: Double? }
    let id: String
    let name: String
    let status: String
    let info: Info?

    func host(latest: Sample?, hasTriggeredAlert: Bool) -> MonitoredHost {
        MonitoredHost(id: id, name: name, status: MonitoredHost.Status(rawValue: status) ?? .pending, uptime: info?.u ?? 0, latest: latest, hasTriggeredAlert: hasTriggeredAlert)
    }
}

private struct StatsRecord: Decodable {
    struct Stats: Decodable {
        let cpu: Double?
        let mp: Double?
        let dp: Double?
        /// [sent, received] in bytes per second, left out when both are zero.
        let b: [Double]?
    }

    static let fields = "created,stats.cpu,stats.mp,stats.dp,stats.b"
    static let dateStyle = Date.ISO8601FormatStyle(dateTimeSeparator: .space, includingFractionalSeconds: true)

    let created: String
    let stats: Stats

    func sample() throws -> Sample {
        let traffic = stats.b ?? []
        return Sample(
            date: try Self.dateStyle.parse(created), cpu: stats.cpu ?? 0, memory: stats.mp ?? 0, disk: stats.dp ?? 0,
            sent: traffic.first ?? 0, received: traffic.count > 1 ? traffic[1] : 0)
    }
}
