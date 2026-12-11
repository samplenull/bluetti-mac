import SwiftUI

struct NotificationSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var service: TelegramNotifications

    private enum EditMode { case bot, chat }
    @State private var editing: EditMode?
    @State private var config = TelegramConfig()
    @State private var savedToken = false
    @State private var initialized = false
    @State private var token = ""
    @State private var checkedToken: String?
    @State private var testedDestination: String?
    @State private var chats: [TelegramPrivateChat] = []
    @State private var working = false
    @State private var result = ""
    @State private var failed = false
    @State private var confirmRemove = false
    @State private var showGuide = false

    private var hasConnection: Bool { savedToken && !service.config.chatID.isEmpty }
    private var draft: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var destination: String { draft + "|" + config.chatID.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var verified: Bool { editing != .bot || (!draft.isEmpty && checkedToken == draft) }
    private var canSaveConnection: Bool {
        verified && !config.chatID.isEmpty && testedDestination == destination
    }

    var body: some View {
        Section("macOS") {
            Toggle("macOS notifications", isOn: Binding(
                get: { service.nativeEnabled },
                set: { service.setNativeEnabled($0) }
            ))
            .toggleStyle(.switch)
            .disabled(service.nativeRequesting)
            Button("Send Test Notification") {
                service.testNative(reading: model.reading, stale: model.isStale)
            }
            .disabled(!service.nativeEnabled || service.nativeRequesting)
            if service.nativeRequesting { ProgressView().controlSize(.small) }
            if !service.nativeStatus.isEmpty {
                Text(service.nativeStatus).font(.caption).foregroundStyle(.secondary)
            }
            Text("Choose which events appear on this Mac in the table below.")
                .font(.caption).foregroundStyle(.secondary)
        }

        Section("Telegram") {
            Toggle("Telegram notifications", isOn: $config.enabled)
                .disabled(!hasConnection || editing != nil)
            Text("Send /status to your bot to request station data while Telegram is enabled.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledContent("Bot") {
                if let name = service.config.botUsername, let url = URL(string: "https://t.me/\(name)") {
                    Link("@\(name)", destination: url)
                } else {
                    Text(savedToken ? "Saved bot" : "Not connected").foregroundStyle(.secondary)
                }
            }
            LabeledContent("Token", value: savedToken ? "Saved locally" : "Not saved")
            LabeledContent("Chat ID", value: service.config.chatID.isEmpty ? "Not selected" : service.config.chatID)
            if let editing {
                editor(editing)
            } else {
                HStack {
                    Button(hasConnection ? "Change Bot" : "Set Up Bot") { begin(.bot) }
                    Button("Change Chat") { begin(.chat) }.disabled(!savedToken)
                    Spacer()
                    Button("Send Test") { sendTest() }.disabled(!hasConnection)
                }
                if savedToken && service.config.botUsername == nil {
                    Button("Check Saved Bot") { verifySavedBot() }
                }
            }
            if !result.isEmpty {
                Text(result).font(.caption)
                    .foregroundStyle(failed ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if working { ProgressView().controlSize(.small) }
        }
        .disabled(working)
        .onAppear {
            service.setChatEditing(editing != nil)
            guard !initialized else { return }
            initialized = true
            config = service.config
            do {
                savedToken = try service.hasSavedToken()
            } catch {
                savedToken = false
                report(error)
            }
            showGuide = !hasConnection
            if hasConnection && config.botUsername == nil { verifySavedBot() }
        }

        Section {
            DisclosureGroup("How to set up Telegram", isExpanded: $showGuide) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("1. Create a bot").font(.callout.weight(.semibold))
                        Link("Open @BotFather in Telegram", destination: URL(string: "https://t.me/BotFather")!)
                        Text("Send /newbot, choose a name and a unique username ending in bot, then copy the API token.")
                    }
                    step("2. Connect your bot", "Choose Set Up Bot or Change Bot, paste the token and click Check Bot. Open the bot link.")
                    step("3. Find your chat", "Press Start, send any message to the bot, click Detect Chat and select your own chat with Use.")
                    step("4. Test and enable", "Click Send Test. When the message arrives, click Save Connection. Enable notifications, choose your events and click Save Settings.")
                    step("Change a destination", "Change Bot replaces the token; Change Chat keeps your bot. Test and save the new destination. Cancel keeps the existing connection.")
                    Text("The token is stored in a private local configuration file, not encrypted. Keep it out of shared backups and repositories. The Mac must be running, connected to the station and online for immediate delivery. No separate server is required.")
                        .foregroundStyle(.secondary)
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .fixedSize(horizontal: false, vertical: true)
            }
        }

        Section("Events") {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                GridRow {
                    Text("Event")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Telegram").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .gridColumnAlignment(.center)
                    Text("macOS").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .gridColumnAlignment(.center)
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    eventLabel("AC input lost", symbol: "bolt.slash.fill", tint: .flowRed)
                    eventCheckbox("AC input lost, Telegram", $config.notifyLost)
                    eventCheckbox("AC input lost, macOS", localRoute(\.lost))
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    eventLabel("AC input restored", symbol: "bolt.fill", tint: .flowGreen)
                    eventCheckbox("AC input restored, Telegram", $config.notifyRestored)
                    eventCheckbox("AC input restored, macOS", localRoute(\.restored))
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    eventLabel("Low battery warning", symbol: "battery.25percent", tint: .orange)
                    eventCheckbox("Low battery warning, Telegram", Binding(
                        get: { config.warningEnabled }, set: { config.batteryWarningEnabled = $0 }))
                    eventCheckbox("Low battery warning, macOS", localRoute(\.warning))
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    eventLabel("Critical battery alert", symbol: "battery.0percent", tint: .flowRed)
                    eventCheckbox("Critical battery alert, Telegram", Binding(
                        get: { config.criticalEnabled }, set: { config.batteryCriticalEnabled = $0 }))
                    eventCheckbox("Critical battery alert, macOS", localRoute(\.critical))
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    eventLabel("Battery fully charged", symbol: "battery.100percent", tint: .flowGreen)
                    eventCheckbox("Battery fully charged, Telegram", Binding(
                        get: { config.fullEnabled }, set: { config.notifyFull = $0 }))
                    eventCheckbox("Battery fully charged, macOS", localRoute(\.full))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(working || editing != nil)

        Section {
            SettingsStepper("AC input confirmation", value: $config.confirmation,
                            in: 5...120, step: 5, display: "\(Int(config.confirmation)) s")
            SettingsStepper("Low battery warning",
                            value: Binding(get: { config.warningPercent },
                                           set: { config.batteryWarningPercent = $0 }),
                            in: max(5, config.criticalPercent + 1)...95,
                            display: "\(config.warningPercent)%")
            SettingsStepper("Critical battery alert",
                            value: Binding(get: { config.criticalPercent },
                                           set: { config.batteryCriticalPercent = $0 }),
                            in: 1...min(90, config.warningPercent - 1),
                            display: "\(config.criticalPercent)%")
        } header: {
            Text("Thresholds")
        } footer: {
            Text("Battery warnings are sent only while discharging. Full charge alerts are sent when the battery reaches 100%.")
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(working || editing != nil)

        Section("Delivery") {
            LabeledContent("Pending", value: String(service.pendingCount))
            LabeledContent("Last confirmed AC input", value: service.confirmed?.rawValue.capitalized ?? "Unknown")
            if !service.status.isEmpty {
                Text(service.status).font(.caption).foregroundStyle(service.blocked ? Color.red : Color.secondary)
            }
            if !service.commandStatus.isEmpty {
                Text(service.commandStatus).font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Button("Save Settings") { save() }
                    .disabled(working || service.sending || editing != nil || (config.enabled && !hasConnection))
                Button("Retry") { service.retry() }
                    .disabled(service.sending || service.pendingCount == 0 || working)
                Spacer()
                Button("Remove credentials", role: .destructive) { confirmRemove = true }
                    .disabled(service.sending || working || (!savedToken && service.config.chatID.isEmpty))
            }
            if service.sending { ProgressView().controlSize(.small) }
        }
        .onDisappear { service.setChatEditing(false) }
        .confirmationDialog("Remove Telegram credentials and queued notifications?", isPresented: $confirmRemove) {
            Button("Remove", role: .destructive) {
                do {
                    try service.removeCredentials()
                    savedToken = false
                    begin(.bot)
                    showGuide = true
                    result = "Credentials removed."
                } catch { report(error) }
            }
        }
    }

    private func eventLabel(_ title: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func eventCheckbox(_ title: String, _ selection: Binding<Bool>) -> some View {
        Toggle(title, isOn: selection)
            .toggleStyle(.checkbox)
            .labelsHidden()
            .accessibilityLabel(title)
    }

    private func localRoute(_ keyPath: WritableKeyPath<NotificationRoutes, Bool>) -> Binding<Bool> {
        Binding(
            get: { config.localRoutes[keyPath: keyPath] },
            set: { enabled in
                var routes = config.localRoutes
                routes[keyPath: keyPath] = enabled
                config.nativeRoutes = routes
            }
        )
    }

    @ViewBuilder
    private func editor(_ mode: EditMode) -> some View {
        Text(mode == .bot ? "New bot connection" : "New recipient").font(.callout.weight(.semibold))
        if mode == .bot {
            SecureField("New bot token", text: $token, prompt: Text("Paste API token"))
                .onChange(of: token) { _, _ in
                    guard editing == .bot else { return }
                    checkedToken = nil
                    testedDestination = nil
                    config.botUsername = nil
                    config.chatID = ""
                    chats = []
                    result = ""
                }
            Button("Check Bot") {
                run {
                    let bot = try await service.bot(draftToken: draft)
                    checkedToken = draft
                    config.botUsername = bot.username
                    return "Bot verified. Send it any message, then Detect Chat."
                }
            }
            .disabled(draft.isEmpty)
        }
        if let name = config.botUsername, let url = URL(string: "https://t.me/\(name)") {
            Link("Open @\(name)", destination: url)
        }
        Text("Send a message to the bot before detecting your chat.")
            .font(.caption).foregroundStyle(.secondary)
        Button("Detect Chat") {
            run {
                let bot = try await service.bot(draftToken: draft)
                config.botUsername = bot.username
                chats = try await service.privateChats(draftToken: draft)
                if chats.isEmpty {
                    failed = true
                    return "No private chats found. Send a new message to @\(bot.username) and try again."
                }
                return "Select your own chat, then Send Test."
            }
        }
        .disabled(!verified)
        ForEach(chats) { chat in
            HStack {
                Text(chat.label).font(.caption)
                Spacer()
                Button(config.chatID == String(chat.id) ? "Selected" : "Use") {
                    config.chatID = String(chat.id)
                    testedDestination = nil
                    failed = false
                    result = "Chat selected. Send Test, then Save Connection."
                }
                .disabled(config.chatID == String(chat.id))
            }
        }
        TextField("New Chat ID", text: $config.chatID)
        HStack {
            Button("Send Test") { sendTest() }.disabled(!verified || config.chatID.isEmpty)
            Button("Save Connection") { save() }.disabled(!canSaveConnection || service.sending)
            Spacer()
            Button("Cancel") { cancel() }
        }
        Text("The existing destination remains active until saved. Changing it clears old queued messages and establishes a new baseline.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func begin(_ mode: EditMode) {
        service.setChatEditing(true)
        config = service.config
        editing = mode
        token = ""
        config.chatID = ""
        if mode == .bot { config.botUsername = nil }
        checkedToken = nil
        testedDestination = nil
        chats = []
        result = ""
        failed = false
    }

    private func cancel() {
        service.setChatEditing(false)
        editing = nil
        config = service.config
        token = ""
        checkedToken = nil
        testedDestination = nil
        chats = []
        result = ""
        failed = false
    }

    private func verifySavedBot() {
        run {
            let bot = try await service.bot(draftToken: "")
            service.rememberBotUsername(bot.username)
            config.botUsername = bot.username
            return "Saved bot verified."
        }
    }

    private func sendTest() {
        run {
            testedDestination = nil
            let key = destination
            try await service.test(draftToken: draft, chatID: config.chatID,
                                   reading: model.reading, stale: model.isStale)
            testedDestination = key
            return editing == nil ? "Status notification sent." : "Status sent. Save Connection to apply."
        }
    }

    private func save() {
        guard editing == nil || canSaveConnection else { return }
        do {
            try service.configure(config, draftToken: draft)
            savedToken = try service.hasSavedToken()
            cancel()
            showGuide = !hasConnection
            result = config.enabled || service.nativeEnabled ? "Settings saved. Notifications enabled." :
                "Settings saved. Enable a notification channel to receive events."
        } catch { report(error) }
    }

    private func step(_ title: String, _ description: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.semibold))
            Text(description)
        }
    }

    private func report(_ error: Error) {
        failed = true
        result = (error as? TelegramFailure)?.errorDescription ?? "Telegram operation failed."
    }

    private func run(_ action: @escaping @MainActor () async throws -> String) {
        guard !working else { return }
        working = true
        result = ""
        failed = false
        Task { @MainActor in
            defer { working = false }
            do { result = try await action() }
            catch { report(error) }
        }
    }
}
