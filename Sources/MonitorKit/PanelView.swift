import SwiftUI

struct PanelView: View {
    static let width: CGFloat = 372
    private static let chromeHeight: CGFloat = 90

    let controller: HubController
    let preferences: Preferences
    let isPinned: Bool
    let maxHeight: CGFloat
    let openSettings: () -> Void
    let openServers: () -> Void
    var onHeightChange: (CGFloat) -> Void = { _ in }

    @State private var listHeight: CGFloat = 0

    private var store: MonitorStore { controller.store }
    private var strings: Strings { preferences.strings }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 0) {
                header(now: context.date)
                ScrollView {
                    list(now: context.date).onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.never)
                .frame(height: min(listHeight, maxHeight - Self.chromeHeight))
                HStack {
                    QuietButton(title: store.connection == .notConfigured ? strings.setUpHub : "+ \(strings.addHost)", action: openServers)
                    Spacer()
                    QuietButton(title: strings.settings, action: openSettings)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.backdrop, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line))
        .clipShape(.rect(cornerRadius: 16))
        .onGeometryChange(for: CGFloat.self, of: \.size.height, action: onHeightChange)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func header(now: Date) -> some View {
        HStack {
            Text(strings.title(store.summary)).font(.poppins(13, .medium)).foregroundStyle(Theme.ink)
            Spacer()
            Text(detail(now: now)).font(.poppins(11.5)).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private func detail(now: Date) -> String {
        guard let lastUpdate = store.lastUpdate else { return "" }
        let age = now.timeIntervalSince(lastUpdate)
        if store.connection == .unreachable { return strings.lastData(age) }
        return isPinned ? strings.pinned : store.isLive ? strings.live : strings.updated(age)
    }

    @ViewBuilder private func list(now: Date) -> some View {
        VStack(spacing: 10) {
            if store.connection == .online, store.hosts.isEmpty {
                Text(strings.noHosts).font(.poppins(12)).foregroundStyle(Theme.muted).padding(20)
            }
            ForEach(store.hosts) { host in
                HostCard(host: host, store: store, preferences: preferences, now: now, isHub: host.name == controller.hub, country: controller.countries[host.name])
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
    }
}

extension Strings {
    func title(_ summary: MonitorStore.Summary) -> String {
        switch summary {
        case .notConfigured: noHub
        case .connecting: connecting
        case .unreachable: hubUnreachable
        case .offline(let count): offline(count)
        case .alerting(let count): alerting(count)
        case .online(let count): online(count)
        }
    }
}
