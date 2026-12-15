import SwiftUI

/// Adds a server by typing it in, and removes monitored ones. The first server becomes the hub.
struct ServersView: View {
    let controller: HubController
    let preferences: Preferences
    @State private var name = ""
    @State private var address = ""
    @State private var port = Self.defaultPort
    @State private var password = ""
    @State private var hostToRemove: MonitoredHost?

    private static let defaultPort = "22"
    private var strings: Strings { preferences.strings }
    private var isBusy: Bool { controller.busyServer != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            form
            ForEach(controller.store.hosts) { row($0) }
        }
        .frame(width: 460)
        .background(Theme.surface)
        .confirmationDialog(
            strings.removeQuestion(hostToRemove?.name ?? ""), isPresented: Binding(get: { hostToRemove != nil }, set: { if !$0 { hostToRemove = nil } }),
            presenting: hostToRemove
        ) { host in
            Button(strings.remove, role: .destructive) { Task { await controller.remove(host) } }
        } message: { _ in Text(strings.removeHelp) }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(controller.isConnected ? strings.addHostHelp : "\(strings.chooseHubHelp) \(strings.addHostHelp)")
                .font(.poppins(11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            field(strings.serverName) { TextField("", text: $name) }
            field(strings.serverAddress) { TextField("", text: $address) }
            field(strings.sshPort) { TextField("", text: $port).frame(width: 70) }
            field(strings.rootPassword) { SecureField("", text: $password) }
            HStack(spacing: 10) {
                if let problem = controller.problem {
                    Text(problem).font(.poppins(11)).foregroundStyle(Theme.color(.high)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
                Spacer()
                if let busy = controller.busyServer {
                    ProgressView().controlSize(.small)
                    Text("\(strings.working) \(busy)").font(.poppins(11.5)).foregroundStyle(Theme.muted)
                }
                SolidButton(title: strings.add, action: add).disabled(isBusy || trimmed(name).isEmpty)
            }
        }
        .padding(16)
        .onSubmit(add)
    }

    private func field(_ title: String, @ViewBuilder input: () -> some View) -> some View {
        HStack {
            Text(title).font(.poppins(12.5)).foregroundStyle(Theme.ink).frame(width: 110, alignment: .leading)
            input().textFieldStyle(.roundedBorder).font(.poppins(12)).autocorrectionDisabled().disabled(isBusy).accessibilityLabel(title)
        }
    }

    private func row(_ host: MonitoredHost) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 8) {
                flag(host.name)
                Text(host.name).font(.poppins(13, .semibold)).foregroundStyle(Theme.ink)
                if host.name == controller.hub { HubTag(strings: strings) }
                Spacer()
                if controller.lostHosts.contains(host.name) {
                    QuietButton(title: strings.reconnect) { Task { await controller.reconnect(host) } }.disabled(isBusy)
                }
                QuietButton(title: strings.remove) { hostToRemove = host }.disabled(isBusy)
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    private func flag(_ name: String) -> some View {
        let locale = Locale(identifier: preferences.language.rawValue)
        let regions = Locale.Region.isoRegions.filter { $0.identifier.count == 2 && $0.subRegions.isEmpty }
            .map { (code: $0.identifier, name: locale.localizedString(forRegionCode: $0.identifier) ?? $0.identifier) }
            .sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
        return Menu {
            ForEach(regions, id: \.code) { region in Button("\(Format.flag(region.code)) \(region.name)") { controller.setCountry(region.code, of: name) } }
        } label: { Text(controller.countries[name].map(Format.flag) ?? "🏳️").font(.system(size: 16)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel(strings.country)
    }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func add() {
        guard !isBusy, !trimmed(name).isEmpty else { return }
        Task {
            guard await controller.add(name: trimmed(name), address: trimmed(address), port: trimmed(port), password: password) else { return }
            (name, address, port, password) = ("", "", Self.defaultPort, "")
        }
    }
}

struct HubTag: View {
    let strings: Strings

    var body: some View {
        Text(strings.hub).font(.poppins(10.5)).foregroundStyle(Theme.muted)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line))
    }
}
