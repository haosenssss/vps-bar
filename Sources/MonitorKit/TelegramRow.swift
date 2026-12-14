import SwiftUI

struct TelegramRow: View {
    let controller: HubController
    let strings: Strings
    @State private var token = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(strings.telegram).font(.poppins(12.5)).foregroundStyle(Theme.ink)
                    Text(help).font(.poppins(11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if controller.isTelegramBusy { ProgressView().controlSize(.small) }
                if controller.isTelegramConnected == true {
                    QuietButton(title: strings.sendTest) { Task { await controller.testTelegram() } }
                    QuietButton(title: strings.disconnect) { Task { await controller.disconnectTelegram() } }
                }
            }
            if controller.isTelegramConnected == false {
                HStack {
                    SecureField(strings.botToken, text: $token).textFieldStyle(.roundedBorder).font(.poppins(12)).onSubmit(connect)
                    SolidButton(title: strings.connect, action: connect).disabled(token.isEmpty || controller.isTelegramBusy)
                }
            }
            if let message = controller.telegramMessage {
                Text(message).font(.poppins(11)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .task { await controller.loadTelegram() }
    }

    private var help: String {
        switch controller.isTelegramConnected {
        case true: strings.telegramConnected
        case false: strings.telegramHelp
        default: strings.connecting
        }
    }

    private func connect() {
        Task {
            await controller.connectTelegram(token: token)
            if controller.isTelegramConnected == true { token = "" }
        }
    }
}
