import AppKit
import Testing
@testable import MonitorKit

/// Shows the real panel for a moment, with data from a real hub: VPSBAR_* set and PANEL_TEST=1
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PANEL_TEST"] != nil))
@MainActor struct StatusItemTests {
    private func settle(_ milliseconds: Int) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }

    @Test func opensGrowsAndCloses() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let connection = try #require(HubConnection.fromEnvironment())
        let store = MonitorStore(hub: BeszelClient(login: connection.login, baseURL: connection.baseURL))
        let defaults = UserDefaults(suiteName: "panel-test")!
        let hub = HubController(store: store, defaults: defaults) { Strings(.english) }
        let controller = StatusItemController(controller: hub, preferences: Preferences(defaults: defaults), openSettings: {}, openServers: {})
        await store.refresh()
        #expect(store.connection == .online && store.hosts.first?.latest != nil)

        controller.handle(.pointerEntered)
        #expect(!controller.panel.isVisible)
        try await settle(700)
        #expect(controller.panel.isVisible && controller.panel.alphaValue == 1)
        let closedHeight = controller.panel.frame.height, top = controller.panel.frame.maxY
        #expect((100...400).contains(closedHeight))

        store.toggle(try #require(store.hosts.first).id)
        store.select(.hour)
        try await settle(800)
        guard case .loaded(let samples) = store.history else { Issue.record("no history"); return }
        #expect(!samples.isEmpty)
        #expect(controller.panel.frame.height > closedHeight + 150, "the panel grows with the charts")
        #expect(controller.panel.frame.maxY == top, "and stays attached to the menu bar")
        #expect(try #require(NSScreen.main).frame.contains(controller.panel.frame))

        controller.handle(.pointerLeft)
        try await settle(500)
        #expect(!controller.panel.isVisible && !store.isPanelOpen)

        controller.handle(.iconClicked)
        controller.handle(.pointerLeft)
        try await settle(500)
        #expect(controller.panel.isVisible, "pinned")
        controller.panel.cancelOperation(nil)
        #expect(!controller.panel.isVisible)
        store.stop()
    }
}
