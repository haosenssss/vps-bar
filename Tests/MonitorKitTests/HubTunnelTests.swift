import Foundation
import Testing
@testable import MonitorKit

@Test func hostNameCannotBecomeAnOption() {
    let arguments = HubTunnel.arguments(host: "-oProxyCommand=evil", localPort: 5000, hubPort: 8090)
    let separator = arguments.firstIndex(of: "--")
    #expect(separator != nil && arguments[separator! + 1] == "-oProxyCommand=evil")
    #expect(arguments.contains("127.0.0.1:5000:127.0.0.1:8090"), "only this Mac may use the tunnel")
}

@Test func reportsWhySSHFailed() async {
    let tunnel = HubTunnel(host: "host.invalid")
    await #expect { _ = try await tunnel.baseURL() } throws: { error in
        guard case HubError.tunnelFailed(let reason) = error else { return false }
        return reason.contains("host.invalid")
    }
}

/// Read-only check against real machines: TUNNEL_TEST=<ssh host>:<port that speaks HTTP there>
@Test(.enabled(if: ProcessInfo.processInfo.environment["TUNNEL_TEST"] != nil))
func opensReusesAndReopensARealTunnel() async throws {
    let parts = ProcessInfo.processInfo.environment["TUNNEL_TEST"]!.split(separator: ":")
    let tunnel = HubTunnel(host: String(parts[0]), hubPort: UInt16(parts[1])!)
    let session = URLSession(configuration: BeszelClient.sessionConfiguration())
    let first = try await tunnel.baseURL()
    #expect(try await tunnel.baseURL() == first)
    #expect(((try await session.data(from: first)).1 as? HTTPURLResponse) != nil)
    await tunnel.close()
    let second = try await tunnel.baseURL()
    #expect(((try await session.data(from: second)).1 as? HTTPURLResponse) != nil)
    await tunnel.close()
}
