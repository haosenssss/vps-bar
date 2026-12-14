import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var preferences: Preferences
    let controller: HubController
    let openServers: () -> Void

    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemFailed = false

    private var strings: Strings { preferences.strings }

    var body: some View {
        VStack(spacing: 0) {
            row(strings.languageLabel) {
                SegmentedChoice(values: Language.allCases, selection: preferences.language, title: \.name) { preferences.language = $0 }
            }
            row(strings.appearance) {
                SegmentedChoice(values: AppearanceMode.allCases, selection: preferences.appearance, title: strings.name) { preferences.appearance = $0 }
            }
            row(strings.color, help: strings.name(preferences.palette)) { swatches }
            row(strings.openAtLogin, help: loginItemFailed ? strings.loginItemFailed : nil) {
                Toggle(strings.openAtLogin, isOn: Binding(get: { opensAtLogin }, set: { setOpensAtLogin($0) })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            HubRow(controller: controller, strings: strings, openServers: openServers)
            Rectangle().fill(Theme.line).frame(height: 1)
            if controller.isConnected {
                TelegramRow(controller: controller, strings: strings)
                Rectangle().fill(Theme.line).frame(height: 1)
                AlertRow(controller: controller, strings: strings)
                Rectangle().fill(Theme.line).frame(height: 1)
                row("Beszel", help: strings.beszelHelp) {
                    HStack(spacing: 2) {
                        QuietButton(title: strings.copyPassword) { controller.copyPassword() }
                        QuietButton(title: strings.openBeszel) { Task { await controller.openBeszel() } }
                    }
                }
            }
            HStack {
                Spacer()
                QuietButton(title: strings.quit) { NSApplication.shared.terminate(nil) }
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
        }
        .frame(width: 480)
        .background(Theme.surface)
    }

    private var swatches: some View {
        HStack(spacing: 4) {
            ForEach(Palette.allCases, id: \.self) { palette in
                let isSelected = palette == preferences.palette
                Button { preferences.palette = palette } label: {
                    Circle().fill(palette.color).frame(width: 18, height: 18).padding(5)
                        .overlay(Circle().strokeBorder(isSelected ? Theme.ink : .clear, lineWidth: 2))
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(strings.name(palette))
                .accessibilityLabel(strings.name(palette))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func row(_ title: String, help: String? = nil, @ViewBuilder control: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.poppins(12.5)).foregroundStyle(Theme.ink)
                    if let help { Text(help).font(.poppins(11)).foregroundStyle(Theme.muted) }
                }
                Spacer()
                control()
            }
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 50)
            Rectangle().fill(Theme.line).frame(height: 1)
        }
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginItemFailed = false
        } catch {
            NSLog("Login item change failed: \(error)")
            loginItemFailed = true
        }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}
