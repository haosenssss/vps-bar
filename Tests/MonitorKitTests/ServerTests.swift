import Foundation
import Testing
@testable import MonitorKit

/// The whole life of a hub and its hosts on throwaway servers, see Tests/servers/up.sh
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SERVERS"] != nil))
struct ServerTests {
    private let ssh = SSH(configFile: ProcessInfo.processInfo.environment["SERVERS"]) {
        try String(contentsOf: URL(filePath: #filePath).appending(path: "../../../Scripts/remote.sh").standardized, encoding: .utf8)
    }

    private func shell(_ command: String, on name: String) async throws -> Command.Result {
        try await Command.run("/usr/bin/ssh", ssh.configArguments + [name, command])
    }

    @Test func installsConnectsAndRemoves() async throws {
        let manager = HubManager(ssh: ssh)
        await #expect(throws: HubError.self) { try await manager.setUpHub(on: "hub-test", password: "quotes ' and \\ break") }
        let password = "Throwaway1234567890"
        try await manager.setUpHub(on: "hub-test", password: password)
        await #expect(throws: HubError.message("hub-test: A hub is already installed here")) {
            try await manager.setUpHub(on: "hub-test", password: password)
        }

        let tunnel = HubTunnel(ssh: ssh, host: "hub-test")
        let client = BeszelClient(login: HubLogin(email: HubManager.email, password: password)) { try await tunnel.baseURL() }
        #expect(try await client.hosts().isEmpty)

        try await manager.add("hub-test", hub: "hub-test", client: client)
        try await manager.add("host-test", hub: "hub-test", client: client)
        var hosts = try await client.hosts()
        #expect(hosts.map(\.name) == ["host-test", "hub-test"] && hosts.allSatisfy { $0.status == .up })
        await #expect(throws: HubError.message("host-test: An agent is already installed here")) {
            try await manager.add("host-test", hub: "hub-test", client: client)
        }
        #expect(try await client.hosts().count == 2, "a refused attempt leaves the running agent alone")

        try await checkExposure()
        try await checkTunnelAccountLimits()

        // The token was temporary, a restart must still work without it.
        _ = try await shell("systemctl restart beszel-hub", on: "hub-test")
        _ = try await shell("systemctl restart beszel-tunnel beszel-agent", on: "host-test")
        try await Task.sleep(for: .seconds(25))
        hosts = try await client.hosts()
        #expect(hosts.count == 2 && hosts.allSatisfy { $0.status == .up })

        try await client.saveNotificationAddresses(["telegram://1:a@telegram?chats=2"])
        #expect(try await client.notificationAddresses() == ["telegram://1:a@telegram?chats=2"])
        try await client.saveNotificationAddresses([])
        #expect(try await client.notificationAddresses().isEmpty)

        let host = try #require(hosts.first { $0.name == "host-test" })
        #expect(try await manager.remove(host, hub: "hub-test", client: client) == (nil, false))
        #expect(try await client.hosts().map(\.name) == ["hub-test"])
        #expect(try await shell("ls -d /opt/beszel* /etc/beszel* /var/lib/beszel* /etc/systemd/system/beszel* 2>/dev/null; id beszel-agent", on: "host-test").output == "")
        #expect(try await shell("cat /etc/beszel/tunnel_keys", on: "hub-test").output == "")

        // Adding it again must work after a clean removal.
        try await manager.add("host-test", hub: "hub-test", client: client)
        #expect(try await client.hosts().count == 2)
        try await checkAlpineJoins(hub: "hub-test", client: client)
        try await checkLiveNumbersAndLatency(client)
        await tunnel.close()

        try await checkMove(from: "hub-test", to: "host-test", password: password)
        try await checkMove(from: "host-test", to: "hub-test", password: password)
        try await checkThresholds(password: password)
        try await checkRestoreAfterTheHubDied(password: password)
        try await checkAlpineLeaves(hub: "host-test", password: password)
    }

    private func checkLiveNumbersAndLatency(_ client: BeszelClient) async throws {
        actor Counter {
            var readings: [String: [Reading]] = [:]
            func add(_ id: String, _ reading: Reading) { readings[id, default: []].append(reading) }
        }
        let hosts = try await client.hosts(), counter = Counter()
        #expect(hosts.allSatisfy { $0.os != nil && ($0.details?.memoryTotal ?? 0) > 0 && ($0.details?.diskTotal ?? 0) > 0 })
        let watching = Task { try await client.watch(hostIDs: hosts.map(\.id)) { await counter.add($0, $1) } }
        try await Task.sleep(for: .seconds(8))
        watching.cancel()
        let readings = await counter.readings
        #expect(Set(readings.keys) == Set(hosts.map(\.id)))
        #expect(readings.values.allSatisfy { $0.count >= 4 && $0.allSatisfy { ($0.details?.memoryUsed ?? 0) > 0 } }, "about one every second")

        // As if an older version had installed these two.
        _ = try await shell("sed -i /CAP_NET_RAW/d /etc/systemd/system/beszel-agent.service", on: "host-test")
        _ = try await shell("sed -i 's/; capabilities=.*//' /etc/init.d/beszel-agent", on: "alpine-test")
        for host in hosts { for _ in 1...2 { try await ssh.call("allow_ping", on: host.name) } }
        #expect(try await shell("grep -c CAP_NET_RAW /etc/systemd/system/beszel-agent.service", on: "host-test").output == "1")
        for host in hosts {
            let capabilities = try await shell("grep CapEff /proc/$(pidof beszel-agent)/status", on: host.name).output
            #expect(capabilities.hasSuffix("0000000000002000"), "\(host.name) may send a ping and nothing else: \(capabilities)")
        }
        for _ in 1...2 { try await client.watchLatency(hostIDs: hosts.map(\.id)) }
        #expect(try await client.monitors().count == hosts.count * Carrier.allCases.count, "the second call adds nothing")
        try await Task.sleep(for: .seconds(130))
        for host in hosts {
            let probes = try await client.latency(hostID: host.id)
            #expect(probes.count == Carrier.allCases.count)
            #expect(probes.values.allSatisfy { !$0.isEmpty && ($0.combined?.delay ?? 0) > 0.1 && ($0.combined?.delay ?? 0) < 5000 }, "\(host.name): \(probes)")
        }
        #expect(try await ssh.call("country", on: "host-test").wholeMatch(of: /[A-Z][A-Z0-9]/) != nil)
    }

    /// Alpine has OpenRC instead of systemd and starts without bash. From here on it follows every move of the hub.
    private func checkAlpineJoins(hub: String, client: BeszelClient) async throws {
        func isUp() async throws -> Bool { try await client.hosts().first { $0.name == "alpine-test" }?.status == .up }
        #expect(try await shell("command -v bash", on: "alpine-test").status != 0)
        try await HubManager(ssh: ssh).add("alpine-test", hub: hub, client: client)
        #expect(try await isUp())
        let listening = try await shell("netstat -ltn | awk '{print $4}'", on: "alpine-test").output
        #expect(listening.contains("127.0.0.1:45877") && !listening.contains("45876"))
        #expect(try await shell("ps -o user,comm | grep -E ' (ssh|beszel-agent)$' | awk '{print $1}' | sort -u", on: "alpine-test").output == "beszel-a")
        await #expect(throws: HubError.message("alpine-test: An agent is already installed here")) {
            try await HubManager(ssh: ssh).add("alpine-test", hub: hub, client: client)
        }

        let processes = "pidof beszel-agent; pidof ssh"
        let before = try await shell(processes, on: "alpine-test").output
        _ = try await shell("kill -9 $(pidof beszel-agent) $(pidof ssh)", on: "alpine-test")
        try await Task.sleep(for: .seconds(25))
        let after = try await shell(processes, on: "alpine-test").output
        #expect(after != before && after.split(separator: "\n").count == 2, "both come back after a crash")
        #expect(try await isUp())

        _ = try await Command.run("/usr/local/bin/docker", ["restart", "alpine-test"])
        try await Task.sleep(for: .seconds(30))
        #expect(try await isUp(), "both come back after a reboot")
    }

    private func checkAlpineLeaves(hub: String, password: String) async throws {
        let (tunnel, client) = connect(hub, password)
        let host = try #require(try await client.hosts().first { $0.name == "alpine-test" })
        #expect(host.status == .up)
        #expect(try await HubManager(ssh: ssh).remove(host, hub: hub, client: client) == (nil, false))
        #expect(try await shell("ls -d /opt/beszel* /etc/beszel* /var/lib/beszel* /etc/init.d/beszel* /etc/runlevels/*/beszel* 2>/dev/null; id beszel-agent; pidof beszel-agent ssh", on: "alpine-test").output == "")
        await tunnel.close()
    }

    private func connect(_ name: String, _ password: String) -> (HubTunnel, BeszelClient) {
        let tunnel = HubTunnel(ssh: ssh, host: name)
        return (tunnel, BeszelClient(login: HubLogin(email: HubManager.email, password: password)) { try await tunnel.baseURL() })
    }

    private func checkThresholds(password: String) async throws {
        let (tunnel, client) = connect("hub-test", password)
        let ids = try await client.hosts().map(\.id)
        #expect(try await client.thresholds() == [.cpu: 85, .memory: 85, .disk: 85])
        try await client.setThreshold(.disk, 90, hostIDs: ids)
        #expect(try await client.thresholds() == [.cpu: 85, .memory: 85, .disk: 90])
        try await client.setThreshold(.cpu, 70, hostIDs: [ids[0]])
        #expect(try await client.thresholds() == [.memory: 85, .disk: 90], "different hosts, no common value")
        await tunnel.close()
    }

    /// hub-test is switched off like a dead server, and comes back after its hub was restored on host-test.
    private func checkRestoreAfterTheHubDied(password: String) async throws {
        let manager = HubManager(ssh: ssh)
        let (oldTunnel, oldClient) = connect("hub-test", password), (newTunnel, newClient) = connect("host-test", password)
        let before = try await oldClient.hosts()
        let folder = FileManager.default.temporaryDirectory.appending(path: "restore test \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let backup = folder.appending(path: "backup.tar.gz")
        try await manager.backUp("hub-test", client: oldClient, to: backup)
        #expect(try await shell("systemctl is-active beszel-hub; ls /var/lib/beszel/beszel_data/backups", on: "hub-test").output == "active", "nothing stays on the server")
        await oldTunnel.close()

        let folders = "stat -c '%n %a %U' / /var /var/lib"
        let permissions = try await shell(folders, on: "host-test").output
        _ = try await Command.run("/usr/local/bin/docker", ["stop", "hub-test"])
        await #expect(throws: HubError.self, "without a backup nothing changes") {
            _ = try await manager.move(from: "hub-test", to: "host-test", connect: { newClient }, report: { _ in })
        }
        let failures = try await manager.move(from: "hub-test", to: "host-test", backup: backup, connect: { newClient }, report: { _ in })
        #expect(Array(failures.keys) == ["hub-test"])
        #expect(try await shell(folders, on: "host-test").output == permissions, "unpacking leaves the system folders alone")
        var hosts = try await newClient.hosts()
        #expect(hosts.map(\.id) == before.map(\.id))
        #expect(hosts.first { $0.name == "host-test" }?.status == .up)
        #expect(try await newClient.thresholds() == [.memory: 85, .disk: 90], "the alert settings come from the backup")

        _ = try await Command.run("/usr/local/bin/docker", ["start", "hub-test"])
        for _ in 0..<30 where try await shell("systemctl is-active beszel-hub", on: "hub-test").output != "active" { try await Task.sleep(for: .seconds(1)) }
        #expect(try await shell("systemctl is-active beszel-hub", on: "hub-test").output == "active", "the old hub is back and must be retired")
        try await manager.ssh.call("remove_hub", on: "hub-test")
        try await manager.reconnect(try #require(hosts.first { $0.name == "hub-test" }), hub: "host-test", client: newClient)
        hosts = try await newClient.hosts()
        #expect(hosts.allSatisfy { $0.status == .up })
        #expect(try await shell("systemctl is-active beszel-hub beszel-tunnel beszel-agent", on: "hub-test").output == "inactive\nactive\nactive")
        await newTunnel.close()
    }

    private func checkMove(from old: String, to new: String, password: String) async throws {
        let (oldTunnel, oldClient) = connect(old, password), (newTunnel, newClient) = connect(new, password)
        let before = try await oldClient.hosts()
        let history = try await oldClient.history(hostID: before[0].id, range: .hour).count
        await oldTunnel.close()

        let failures = try await HubManager(ssh: ssh).move(from: old, to: new, connect: { newClient }, report: { _ in })
        #expect(failures == [:])
        let after = try await newClient.hosts()
        #expect(after.map(\.id) == before.map(\.id) && after.allSatisfy { $0.status == .up })
        #expect(try await newClient.history(hostID: before[0].id, range: .hour).count >= history && history > 0, "the history moved along")
        #expect(try await shell("systemctl is-active beszel-hub beszel-tunnel beszel-agent", on: new).output == "active\ninactive\nactive")
        #expect(try await shell("systemctl is-active beszel-hub beszel-tunnel beszel-agent", on: old).output == "inactive\nactive\nactive")
        #expect(try await shell("ls -d /var/lib/beszel /var/lib/beszel-move.tar.gz /etc/ssh/sshd_config.d/60-beszel-tunnel.conf 2>/dev/null", on: old).output == "")
        #expect(try await shell("ls -d /var/lib/beszel.removed-* | wc -l", on: old).output == "1", "the old data is kept")
        await newTunnel.close()
    }

    @Test func movingToAnUnsuitableServerKeepsTheHubRunning() async throws {
        await #expect(throws: HubError.self) {
            _ = try await HubManager(ssh: ssh).move(from: "host-test", to: "host-test", connect: { throw HubError.message("never") }, report: { _ in })
        }
        await #expect(throws: HubError.message("alpine-test: The hub needs a server with systemd, such as Debian or Ubuntu")) {
            _ = try await HubManager(ssh: ssh).move(from: "host-test", to: "alpine-test", connect: { throw HubError.message("never") }, report: { _ in })
        }
        // The restore above left the hub there.
        #expect(try await shell("systemctl is-active beszel-hub", on: "host-test").output == "active")
    }

    private func checkExposure() async throws {
        let listening = try await shell("ss -ltnH | awk '{print $4}' | sort -u", on: "host-test").output
        #expect(listening.contains("127.0.0.1:45877") && !listening.contains("45876"))
        let outside = try await shell("curl -s -m 3 http://hub-test:8090/api/health; echo status $?", on: "host-test").output
        #expect(outside == "status 7", "the hub must refuse direct connections")
        let secrets = try await shell("grep -rl PASSWORD /etc/beszel; stat -c %a /etc/beszel/hub.env /var/lib/beszel", on: "hub-test").output
        #expect(secrets == "600\n700")
        #expect(try await shell("stat -c '%a %U' /etc/beszel-agent/tunnel_key /etc/beszel-agent/agent.env", on: "host-test").output == "600 beszel-agent\n600 root")
    }

    /// What someone could do with the key of a broken-in server.
    private func checkTunnelAccountLimits() async throws {
        let options = "-F none -p 2222 -i /etc/beszel-agent/tunnel_key -o UserKnownHostsFile=/etc/beszel-agent/known_hosts -o HostKeyAlias=beszel-hub -o BatchMode=yes"
        func attempt(_ arguments: String) async throws -> Command.Result {
            try await shell("timeout 10 ssh \(options) \(arguments)", on: "host-test")
        }
        let command = try await attempt("beszel-tunnel@hub-test id")
        #expect(command.status != 0 && !command.output.contains("uid="), "commands must not run")
        #expect(try await attempt("-W 127.0.0.1:2222 beszel-tunnel@hub-test").output == "", "only the hub port may be reached")
        #expect(try await attempt("-W 127.0.0.1:2222 beszel-tunnel@hub-test").status != 0)
        #expect(try await attempt("-o ExitOnForwardFailure=yes -NR 127.0.0.1:9000:127.0.0.1:2222 beszel-tunnel@hub-test").status == 255)
        #expect(try await attempt("root@hub-test id").status == 255, "the key must not open other accounts")
        let root = try await shell("echo still works", on: "hub-test")
        #expect(root.output == "still works")
    }

    @Test(arguments: ["host-test", "alpine-test"]) func passwordIsUsedOnceToInstallAKey(on container: String) async throws {
        let published = try await Command.run("/usr/local/bin/docker", ["port", container, "2222"]).output
        let port = try #require(published.split(separator: ":").last.map(String.init))
        let server = try #require(NewServer(name: "typed-\(container)", address: "127.0.0.1", port: port))
        let askpass = URL(filePath: #filePath).appending(path: "../../../Scripts/askpass.sh").standardized.path(percentEncoded: false)
        let config = try String(contentsOfFile: ssh.configPath, encoding: .utf8)

        await #expect(throws: HubError.self) { try await ssh.enroll(server, password: "wrong", askpass: askpass) }
        #expect(try String(contentsOfFile: ssh.configPath, encoding: .utf8) == config, "a wrong password changes nothing")

        try await ssh.enroll(server, password: "Throwaway pass\"word", askpass: askpass)
        #expect(try ssh.isConfigured(server.name))
        #expect(try await ssh.address(of: server.name) == SSHAddress(user: "root", hostname: "127.0.0.1", port: server.port))
        #expect(try await shell("hostname", on: server.name).output == container)
        #expect(try String(contentsOfFile: ssh.configPath, encoding: .utf8).hasPrefix(config))
    }

    /// After a reinstall the server has a new host key and no longer knows the app's key, which blocked adding it again.
    @Test func reinstalledServerCanBeAddedAgainAfterItWasRemoved() async throws {
        let published = try await Command.run("/usr/local/bin/docker", ["port", "host-test", "2222"]).output
        let port = try #require(published.split(separator: ":").last.map(String.init))
        let server = try #require(NewServer(name: "again", address: "127.0.0.1", port: port))
        let askpass = URL(filePath: #filePath).appending(path: "../../../Scripts/askpass.sh").standardized.path(percentEncoded: false)
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let config = folder.appending(path: "config").path(percentEncoded: false), knownHosts = folder.appending(path: "known_hosts").path(percentEncoded: false)
        // Unlike the other tests, host keys are checked here.
        try "UserKnownHostsFile \(knownHosts)\nLogLevel ERROR\n".write(toFile: config, atomically: true, encoding: .utf8)
        let local = SSH(configFile: config, script: ssh.script)
        func logsIn() async -> Bool { await local.logsIn("again") }

        try await local.enroll(server, password: "Throwaway pass\"word", askpass: askpass)
        #expect(await logsIn())

        // The reinstall, as the Mac sees it. The app also gets here when the server was never removed in it.
        let newKey = folder.appending(path: "new_host_key").path(percentEncoded: false)
        _ = try await Command.run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", newKey])
        let publicKey = try String(contentsOfFile: newKey + ".pub", encoding: .utf8).split(separator: " ").prefix(2).joined(separator: " ")
        try "[127.0.0.1]:\(port) \(publicKey)\n".write(toFile: knownHosts, atomically: true, encoding: .utf8)
        #expect(try await shell("sed -i '/ again$/d' /root/.ssh/authorized_keys", on: "host-test").status == 0)
        #expect(await !logsIn())

        // Under another name, the old host key at the address must not keep the password from being sent.
        let renamed = try #require(NewServer(name: "again2", address: "127.0.0.1", port: port))
        try await local.enroll(renamed, password: "Throwaway pass\"word", askpass: askpass)
        #expect(await local.logsIn("again2"))

        // Under the same name, the app takes back its old entry first. The host key stays, again2 needs it.
        #expect(await !logsIn())
        try await local.forget("again")
        #expect(try !local.isConfigured("again"))
        try await local.enroll(server, password: "Throwaway pass\"word", askpass: askpass)
        #expect(await logsIn())

        // Removing takes the app's key off the server, unless root could not log in with a password afterwards.
        let passwordOff = "/etc/ssh/sshd_config.d/00-password-off.conf"
        #expect(try await shell("printf 'PasswordAuthentication no\\nKbdInteractiveAuthentication no\\n' > \(passwordOff)", on: "host-test").status == 0)
        #expect(try await !local.takeOwnKeyOff("again"))
        #expect(await logsIn())
        #expect(try await shell("rm \(passwordOff)", on: "host-test").status == 0)
        #expect(try await local.takeOwnKeyOff("again"))
        #expect(await !logsIn())
        #expect(try await shell("true", on: "host-test").status == 0, "other keys stay")
    }

    @Test func failedAttemptLeavesNothingBehind() async throws {
        let client = BeszelClient(login: HubLogin(email: "", password: "")) { throw HubError.message("no hub") }
        await #expect(throws: HubError.message("no hub")) { try await HubManager(ssh: ssh).add("host-test", hub: "hub-test", client: client) }
        await #expect(throws: HubError.self) { try await HubManager(ssh: ssh).setUpHub(on: "nowhere.invalid", password: "x") }
    }
}
