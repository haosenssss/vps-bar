import SwiftUI

/// Shows where the hub runs and moves it to another monitored host.
struct HubRow: View {
    let controller: HubController
    let strings: Strings
    let openServers: () -> Void
    @State var target: String?

    private var others: [String] { controller.moveTargets }
    /// Only a hub that does not answer is continued from a backup.
    private var usableBackup: Date? { controller.store.connection == .unreachable ? controller.lastBackup : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(strings.hubLocation).font(.poppins(12.5)).foregroundStyle(Theme.ink)
                    Text(controller.hub != nil && others.isEmpty ? strings.noOtherHost : strings.hubHelp).font(.poppins(11)).foregroundStyle(Theme.muted)
                    if controller.hub != nil {
                        Text(strings.lastBackup(controller.lastBackup.map { Date.now.timeIntervalSince($0) })).font(.poppins(11)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer()
                if let hub = controller.hub { picker(hub) } else { QuietButton(title: strings.setUpHub, action: openServers) }
            }
            if let step = controller.moveStep {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(strings.describe(step)).font(.poppins(11.5)).foregroundStyle(Theme.muted)
                }
            } else if let target {
                confirmation(target, backup: usableBackup)
            } else if let problem = controller.problem ?? controller.backupProblem {
                Text(problem).font(.poppins(11)).foregroundStyle(Theme.color(.high)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func picker(_ hub: String) -> some View {
        Picker(strings.hubLocation, selection: Binding(get: { target ?? hub }, set: { target = $0 == hub ? nil : $0 })) {
            ForEach([hub] + others, id: \.self) { Text($0) }
        }
        .labelsHidden().fixedSize()
        .disabled(others.isEmpty || controller.busyServer != nil)
    }

    private func confirmation(_ name: String, backup: Date?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(backup.map { strings.restoreQuestion(from: controller.hub ?? "", to: name, age: Date.now.timeIntervalSince($0)) } ?? strings.moveQuestion(name)).font(.poppins(11.5)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            HStack {
                SolidButton(title: backup == nil ? strings.moveHub : strings.restoreHub) {
                    target = nil
                    Task { await controller.moveHub(to: name, fromBackup: backup != nil) }
                }
                QuietButton(title: strings.cancel) { target = nil }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.raised, in: .rect(cornerRadius: 8))
    }
}
