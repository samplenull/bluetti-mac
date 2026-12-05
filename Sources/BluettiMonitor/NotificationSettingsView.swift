import AppKit
import SwiftUI

struct NotificationSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var service: TelegramNotifications
    @State private var config = TelegramConfig()
    @State private var token = ""
    @State private var botUsername = ""
    @State private var chats: [TelegramPrivateChat] = []
    @State private var connectionResult = ""
    @State private var connectionFailed = false
    @State private var working = false
    @State private var result = ""
    @State private var failed = false
    @State private var confirmRemove = false
    @State private var showSetupGuide = false

    var body: some View {
        Section {
            DisclosureGroup("How to set up Telegram", isExpanded: $showSetupGuide) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("1. Create a bot").font(.callout.weight(.semibold))
                        Link("Open @BotFather in Telegram", destination: URL(string: "https://t.me/BotFather")!)
                        Text("Send /newbot, choose a name and a unique username ending in bot, then copy the API token.")
                    }
                    setupStep("2. Connect your bot",
                              "Paste the token below and click Check Bot. Open the displayed bot link.")
                    setupStep("3. Find your chat",
                              "Press Start in the bot's private chat, send any message, then click Detect Chat here. Select your own chat with Use.")
                    setupStep("4. Test and enable",
                              "Click Send Test and check that the message arrives. Turn on Telegram notifications, choose the events you want, then click Save in Delivery below.")
                    Text("Keep your token private. The Mac must be running, connected to the station and online for immediate notifications. No separate server is required.")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        Section {
            Toggle("Telegram notifications", isOn: $config.enabled)
            SecureField("Bot token", text: $token, prompt: Text("Enter or keep saved token"))
                .onChange(of: token) { _, _ in
                    botUsername = ""
                    chats = []
                    connectionResult = ""
                }
            HStack {
                Button("Check Bot") {
                    connect {
                        let bot = try await service.bot(draftToken: token)
                        botUsername = bot.username
                        return "Bot verified. Send it any message, then Detect Chat."
                    }
                }
                if !botUsername.isEmpty,
                   let url = URL(string: "https://t.me/\(botUsername)") {
                    Link("@\(botUsername)", destination: url)
                }
            }
            if config.chatID.isEmpty {
                Text("Send any message to your bot before detecting your chat.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Detect Chat") {
                    connect {
                        let bot = try await service.bot(draftToken: token)
                        botUsername = bot.username
                        chats = []
                        chats = try await service.privateChats(draftToken: token)
                        if chats.isEmpty {
                            connectionFailed = true
                            return "No private chats in pending updates. Send a new message to @\(bot.username) and try again."
                        }
                        return "Select your chat below, then Send Test."
                    }
                }
                Button("Send Test") {
                    connect {
                        try await service.test(draftToken: token, chatID: config.chatID,
                                               reading: model.reading, stale: model.isStale)
                        return "Status notification sent."
                    }
                }
                .disabled(config.chatID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if !chats.isEmpty {
                ForEach(chats) { chat in
                    HStack {
                        Text(chat.label).font(.caption)
                        Spacer()
                        Button(config.chatID == String(chat.id) ? "Selected" : "Use") {
                            config.chatID = String(chat.id)
                            connectionFailed = false
                            connectionResult = "Chat selected. Send Test, then Save."
                        }
                        .disabled(config.chatID == String(chat.id))
                    }
                }
            }
            TextField("Chat ID", text: $config.chatID)
            if !connectionResult.isEmpty {
                Text(connectionResult).font(.caption)
                    .foregroundStyle(connectionFailed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if working { ProgressView().controlSize(.small) }
        } header: {
            Text("Telegram")
        } footer: {
            Text("The token is stored in macOS Keychain after saving. Use a dedicated bot.")
        }
        .disabled(working)

        Section {
            Toggle("AC input lost", isOn: $config.notifyLost)
            Toggle("AC input restored", isOn: $config.notifyRestored)
            Stepper(value: $config.confirmation, in: 5...120, step: 5) {
                Text("Confirmation: \(Int(config.confirmation)) s")
            }
        } header: {
            Text("Events")
        } footer: {
            Text("Requires valid voltage readings. No events are inferred from BLE errors. The first confirmed state is silent.")
        }
        .disabled(working)

        Section("Delivery") {
            LabeledContent("Pending", value: String(service.pendingCount))
            LabeledContent("Last confirmed AC input", value: service.confirmed?.rawValue.capitalized ?? "Unknown")
            if !service.status.isEmpty {
                Text(service.status).font(.caption).foregroundStyle(service.blocked ? Color.red : Color.secondary)
            }
            if !result.isEmpty {
                Text(result).font(.caption).foregroundStyle(failed ? Color.red : Color.secondary)
            }
            HStack {
                Button("Save") {
                    do {
                        try service.configure(config, draftToken: token)
                        config = service.config
                        token = ""
                        failed = false
                        result = "Settings saved."
                        if !config.chatID.isEmpty { showSetupGuide = false }
                    } catch { show(error) }
                }
                .disabled(working || service.sending)
                Button("Retry") { service.retry() }
                    .disabled(service.sending || service.pendingCount == 0 || working)
                Spacer()
                Button("Remove credentials", role: .destructive) { confirmRemove = true }
                    .disabled(service.sending || working)
            }
            if working || service.sending { ProgressView().controlSize(.small) }
        }
        .confirmationDialog("Remove Telegram credentials and queued notifications?",
                            isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                do {
                    try service.removeCredentials()
                    config = service.config
                    token = ""
                    botUsername = ""
                    chats = []
                    connectionResult = ""
                    connectionFailed = false
                    failed = false
                    result = "Credentials removed."
                    showSetupGuide = true
                } catch { show(error) }
            }
        }
        .onAppear {
            config = service.config
            showSetupGuide = config.chatID.isEmpty
        }
    }

    private func setupStep(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.semibold))
            Text(description)
        }
    }

    private func show(_ error: Error) {
        failed = true
        result = (error as? TelegramFailure)?.errorDescription ?? "Telegram operation failed."
    }

    private func connect(_ action: @escaping @MainActor () async throws -> String) {
        guard !working else { return }
        working = true
        connectionResult = ""
        connectionFailed = false
        Task { @MainActor in
            defer { working = false }
            do {
                connectionResult = try await action()
            } catch {
                connectionFailed = true
                connectionResult = (error as? TelegramFailure)?.errorDescription ?? "Telegram operation failed."
            }
        }
    }
}
