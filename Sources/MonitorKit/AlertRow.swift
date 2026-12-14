import SwiftUI

/// One limit per measurement, the same for all hosts.
struct AlertRow: View {
    private static let choices = stride(from: 50.0, through: 95, by: 5)

    let controller: HubController
    let strings: Strings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(strings.alertThresholds).font(.poppins(12.5)).foregroundStyle(Theme.ink)
                    Text(strings.alertThresholdsHelp).font(.poppins(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                ForEach(AlertKind.allCases, id: \.self) { kind in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.name(kind)).font(.poppins(10.5)).foregroundStyle(Theme.muted)
                        picker(kind)
                    }
                }
            }
            if let problem = controller.thresholdProblem {
                Text(problem).font(.poppins(11)).foregroundStyle(Theme.color(.high)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .task(id: controller.store.connection) { await controller.loadThresholds() }
    }

    private func picker(_ kind: AlertKind) -> some View {
        let current = controller.thresholds[kind]
        // Beszel also allows values between the steps.
        let values = Set(Self.choices).union(current.map { [$0] } ?? []).sorted()
        return Picker(strings.name(kind), selection: Binding(get: { current }, set: { value in
            guard let value else { return }
            Task { await controller.setThreshold(kind, value) }
        })) {
            if current == nil { Text("–").tag(Double?.none) }
            ForEach(values, id: \.self) { Text("\(Int($0.rounded()))%").tag(Double?.some($0)) }
        }
        .labelsHidden().fixedSize().controlSize(.small)
        .disabled(controller.store.connection != .online || controller.store.hosts.isEmpty)
    }
}
