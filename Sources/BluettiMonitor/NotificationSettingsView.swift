import AppKit
import SwiftUI

struct NotificationSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var service: TelegramNotifications
    @State private var config = TelegramConfig()
    @State private var token = ""
    @State private var pairingCode = "Bluetti-" + UUID().uuidString.lowercased()
    @State private var working = false
    @State private var result = ""
    @State private var failed = false
    @State private var confirmRemove = false

    var body: some View {
        Section {
            Toggle("Telegram notifications", isOn: $config.enabled)
            SecureField("Bot token", text: $token, prompt: Text("Enter or keep saved token"))
            TextField("Chat ID", text: $config.chatID)
            Text("Open your bot, press Start, then send this pairing code.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(pairingCode).font(.caption.monospaced()).textSelection(.enabled)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pairingCode, forType: .string)
                }
            }
            HStack {
                Button("Detect Chat") {
                    run {
                        config.chatID = try await service.detectChat(draftToken: token, code: pairingCode)
                        return "Chat detected. Test and save your settings."
                    }
                }
                Button("Send Test") {
                    run {
                        try await service.test(draftToken: token, chatID: config.chatID,
                                               reading: model.reading, stale: model.isStale)
                        return "Status notification sent."
                    }
                }
                .disabled(config.chatID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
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
                    failed = false
                    result = "Credentials removed."
                } catch { show(error) }
            }
        }
        .onAppear { config = service.config }
    }

    private func show(_ error: Error) {
        failed = true
        result = (error as? TelegramFailure)?.errorDescription ?? "Telegram operation failed."
    }

    private func run(_ action: @escaping @MainActor () async throws -> String) {
        guard !working else { return }
        working = true
        result = ""
        Task { @MainActor in
            defer { working = false }
            do {
                result = try await action()
                failed = false
            } catch { show(error) }
        }
    }
}
