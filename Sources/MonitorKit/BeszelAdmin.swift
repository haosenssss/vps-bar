import Foundation

/// The parts of the Beszel API that change something.
extension BeszelClient {
    private struct Nothing: Decodable {}
    private struct Info: Decodable { let key: String }
    private struct Enrollment: Decodable { let token: String }
    private struct SettingsRecord: Decodable { let id: String }

    private struct UserSettings: Codable {
        var emails: [String]?
        var webhooks: [String]?
    }

    static let backupName = "vps-bar.zip"
    private static let defaultThreshold = Double(Level.highAt)
    private static let alertMinutes = 10.0
    /// Short restarts and one lost minute are not worth a message.
    private static let offlineMinutes = 2.0
    private static let probeSeconds = 30

    private func json(_ object: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: object) }

    func publicKey() async throws -> String {
        let info: Info = try await call("GET", "api/beszel/info")
        return info.key
    }

    /// A token that lets new servers register. It expires after an hour, `closeEnrollment` ends it at once.
    func openEnrollment() async throws -> String {
        let enrollment: Enrollment = try await call("POST", "api/beszel/universal-token", body: json(["enable": 1, "token": UUID().uuidString.lowercased()]))
        return enrollment.token
    }

    func closeEnrollment() async throws {
        let _: Nothing = try await call("POST", "api/beszel/universal-token", body: json(["enable": 0]))
    }

    /// A new host gets the same limits as the others.
    func createAlerts(hostID: String) async throws {
        let limits = try await thresholds()
        try await saveAlert("Status", value: 0, minutes: Self.offlineMinutes, hostIDs: [hostID])
        for kind in AlertKind.allCases { try await setThreshold(kind, limits[kind] ?? Self.defaultThreshold, hostIDs: [hostID]) }
    }

    /// The limits all hosts share. A kind is left out when they differ.
    func thresholds() async throws -> [AlertKind: Double] {
        struct Alert: Decodable { let name: String; let value: Double }
        let alerts: [Alert] = try await list("alerts", ["perPage": "500", "fields": "name,value"])
        return Dictionary(uniqueKeysWithValues: AlertKind.allCases.compactMap { kind in
            let values = Set(alerts.filter { $0.name == kind.rawValue }.map(\.value))
            return values.count == 1 ? values.first.map { (kind, $0) } : nil
        })
    }

    func setThreshold(_ kind: AlertKind, _ percent: Double, hostIDs: [String]) async throws {
        try await saveAlert(kind.rawValue, value: percent, minutes: Self.alertMinutes, hostIDs: hostIDs)
    }

    private func saveAlert(_ name: String, value: Double, minutes: Double, hostIDs: [String]) async throws {
        let body = try json(["name": name, "value": value, "min": minutes, "systems": hostIDs, "overwrite": true])
        let _: Nothing = try await call("POST", "api/beszel/user-alerts", body: body)
    }

    /// The hosts measure their way to the three networks in China. Adds what is missing.
    func watchLatency(hostIDs: [String]) async throws {
        let known = Set(try await monitors().map { [$0.system, $0.target] })
        for hostID in hostIDs {
            for carrier in Carrier.allCases where !known.contains([hostID, carrier.target]) {
                // A ping, because some providers answer TCP connections themselves, which looks like no delay at all.
                let body = try json(["system": hostID, "target": carrier.target, "protocol": "icmp", "interval": Self.probeSeconds, "enabled": true])
                let _: Nothing = try await call("POST", "api/collections/network_monitors/records", body: body)
            }
        }
    }

    /// Packs the data of the running hub into a file on its server.
    func createBackup() async throws {
        // An interrupted attempt may have left one, and the hub does not replace it.
        do { try await deleteBackup() } catch HubError.badResponse(status: 400) {}
        let _: Nothing = try await call("POST", "api/backups", body: json(["name": Self.backupName]), asAdmin: true)
    }

    func deleteBackup() async throws {
        let _: Nothing = try await call("DELETE", "api/backups/\(Self.backupName)", asAdmin: true)
    }

    func delete(hostID: String) async throws {
        let _: Nothing = try await call("DELETE", "api/collections/systems/records/\(hostID)")
    }

    /// Sends a test message from the hub. Throws with the reason when it does not arrive.
    func sendTest(to address: String) async throws {
        struct Outcome: Decodable {
            let err: String?
            enum CodingKeys: CodingKey { case err }
            // The hub answers `false` for success and a text for a failure.
            init(from decoder: Decoder) throws { err = try? decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .err) }
        }
        let outcome: Outcome = try await call("POST", "api/beszel/test-notification", body: json(["url": address]))
        if let reason = outcome.err { throw HubError.message(reason) }
    }

    func notificationAddresses() async throws -> [String] {
        struct Record: Decodable { let settings: UserSettings? }
        struct Records: Decodable { let items: [Record] }
        let records: Records = try await call("GET", "api/collections/user_settings/records")
        return records.items.first?.settings?.webhooks ?? []
    }

    func saveNotificationAddresses(_ addresses: [String]) async throws {
        struct Records: Decodable { let items: [SettingsRecord] }
        let records: Records = try await call("GET", "api/collections/user_settings/records")
        // The hub ignores addresses while creating this record, so they always need an update afterwards.
        let id = if let existing = records.items.first { existing.id } else { try await createSettings() }
        // The login address is made up, so e-mail is switched off.
        let _: Nothing = try await call(
            "PATCH", "api/collections/user_settings/records/\(id)", body: json(["settings": ["emails": [String](), "webhooks": addresses]]))
    }

    private func createSettings() async throws -> String {
        let record: SettingsRecord = try await call("POST", "api/collections/user_settings/records", body: json(["user": try await userID(), "settings": [String: String]()]))
        return record.id
    }
}
