import AppKit
import SwiftUI

/// A hub that needs no tunnel, for testing on this Mac.
struct HubConnection {
    let login: HubLogin
    let baseURL: @Sendable () async throws -> URL

    static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> HubConnection? {
        guard let url = environment["VPSBAR_HUB_URL"].flatMap(URL.init), let email = environment["VPSBAR_EMAIL"],
            let password = environment["VPSBAR_PASSWORD"]
        else { return nil }
        return HubConnection(login: HubLogin(email: email, password: password)) { url }
    }
}

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences = Preferences()
    private lazy var controller = HubController(store: MonitorStore(hub: nil)) { [preferences] in preferences.strings }
    private var statusItem: StatusItemController?
    private lazy var settingsWindow = makeWindow(SettingsView(preferences: preferences, controller: controller) { [weak self] in self?.showServers() })
    private lazy var serversWindow = makeWindow(ServersView(controller: controller, preferences: preferences))

    public func applicationDidFinishLaunching(_ notification: Notification) {
        preferences.applyAppearance()
        NSApplication.shared.mainMenu = Self.editMenu()
        statusItem = StatusItemController(
            controller: controller, preferences: preferences, openSettings: { [weak self] in self?.showSettings() },
            openServers: { [weak self] in self?.showServers() })
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        controller.connect()
        runSetupArguments()
    }

    /// `--add-host <SSH name>` does the same as the window, for setting up from a terminal. The first one becomes the hub.
    private func runSetupArguments() {
        let arguments = CommandLine.arguments
        Task {
            for (flag, server) in zip(arguments, arguments.dropFirst()) {
                if flag == "--add-host" { _ = await controller.add(name: server, address: "", port: "", password: "") }
            }
        }
    }

    @objc private func willSleep() { controller.suspend() }
    @objc private func didWake() { controller.resume() }

    private func showSettings() { show(settingsWindow, title: preferences.strings.settings) }
    private func showServers() {
        show(serversWindow, title: controller.isConnected ? preferences.strings.hosts : preferences.strings.hubLocation)
    }

    private func show(_ window: NSWindow, title: String) {
        window.title = title
        NSApplication.shared.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(_ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    /// Never visible, but without it Command-V does nothing in text fields.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
        let item = NSMenuItem()
        item.submenu = edit
        let menu = NSMenu()
        menu.addItem(item)
        return menu
    }
}
