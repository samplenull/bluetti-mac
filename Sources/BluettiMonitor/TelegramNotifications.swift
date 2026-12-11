import BluettiCore
import Combine
import Foundation

struct NotificationRoutes: Codable, Equatable {
    var lost = false
    var restored = false
    var warning = true
    var critical = true
    var full = false

    func includes(_ level: BatteryAlertLevel) -> Bool {
        switch level {
        case .warning: return warning
        case .critical: return critical
        case .full: return full
        }
    }
}

struct TelegramConfig: Codable, Equatable {
    var enabled = false
    var chatID = ""
    var botUsername: String? = nil
    var notifyLost = true
    var notifyRestored = true
    var confirmation: Double = 15
    // Optional for compatibility with notification settings saved by 1.2.0.
    var batteryWarningEnabled: Bool? = true
    var batteryCriticalEnabled: Bool? = true
    var batteryWarningPercent: Int? = 30
    var batteryCriticalPercent: Int? = 10
    var notifyFull: Bool? = true
    var nativeRoutes: NotificationRoutes? = nil

    var fullEnabled: Bool { notifyFull ?? true }
    var localRoutes: NotificationRoutes { nativeRoutes ?? NotificationRoutes() }
    var telegramRoutes: NotificationRoutes {
        NotificationRoutes(lost: notifyLost, restored: notifyRestored, warning: warningEnabled,
                           critical: criticalEnabled, full: fullEnabled)
    }

    var warningEnabled: Bool { batteryWarningEnabled ?? true }
    var criticalEnabled: Bool { batteryCriticalEnabled ?? true }
    var warningPercent: Int { batteryWarningPercent ?? 30 }
    var criticalPercent: Int { batteryCriticalPercent ?? 10 }
}

private struct PendingTelegramMessage: Codable {
    var id = UUID()
    var presence: GridPresence? = nil
    var batteryLevel: BatteryAlertLevel? = nil
    let text: String
    // Optional for compatibility with queued plain-text messages from older builds.
    var parseMode: String? = nil
    // Optional so queued 1.3.0 messages retain their original formatting.
    var observedAt: Date? = nil
}

private struct NotificationStore: Codable {
    var config = TelegramConfig()
    var stationID = ""
    var snapshot = GridEventDetector.Snapshot()
    var queue: [PendingTelegramMessage] = []
    var nativeEnabled: Bool? = false
    var batterySnapshot: BatteryAlertDetector.Snapshot? = nil
    var nativeBatterySnapshot: BatteryAlertDetector.Snapshot? = nil
}

@MainActor
final class TelegramNotifications: ObservableObject {
    @Published private var store: NotificationStore
    @Published private(set) var sending = false
    @Published private(set) var status = ""
    @Published private(set) var blocked = false
    private let defaults: UserDefaults
    private static let storageKey = "telegramNotificationState.v1"
    private var detector: GridEventDetector
    private var batteryDetector: BatteryAlertDetector
    private var nativeBatteryDetector: BatteryAlertDetector
    private let native = NativeNotifications()
    @Published private(set) var nativeRequesting = false
    @Published private(set) var nativeStatus = ""
    private let secretStore = TelegramSecretStore(url: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BluettiMonitorPersonal/secrets.json"))
    private var cachedToken: String?
    private var migrationFailure: Error?
    private var nextAttempt = Date.distantPast
    private var failures = 0

    @Published private(set) var commandStatus = ""
    private var commandTask: Task<Void, Never>?
    private var commandGeneration = 0
    private var commandOffset: Int64?
    private var nextCommandAttempt = Date.distantPast
    private var commandFailures = 0
    private var menuRegistered = false
    private var nextMenuAttempt = Date.distantPast
    private var editingChat = false
    private var discoveries = 0

    func setChatEditing(_ editing: Bool) {
        guard editingChat != editing else { return }
        editingChat = editing
        commandGeneration += 1
        if !editing { nextCommandAttempt = .distantPast }
    }

    private func resetCommands() {
        commandGeneration += 1
        commandOffset = nil
        nextCommandAttempt = .distantPast
        commandFailures = 0
        menuRegistered = false
        nextMenuAttempt = .distantPast
        commandStatus = ""
    }

    /// One incoming request at a time; independent of the outgoing event queue.
    func pollCommands(statusMessage: @escaping @MainActor () -> String) {
        guard config.enabled, !editingChat, discoveries == 0, commandTask == nil,
              Date() >= nextCommandAttempt else { return }
        let generation = commandGeneration
        commandTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.commandTask = nil }
            do {
                let token = try self.token()
                let chat = try TelegramAPI.chatID(self.config.chatID)
                guard chat > 0 else { throw TelegramFailure.invalidChat }
                if !self.menuRegistered && Date() >= self.nextMenuAttempt {
                    self.nextMenuAttempt = Date().addingTimeInterval(60)
                    do {
                        try await TelegramAPI.registerStatusCommand(token: token, chat: chat)
                        guard self.commandGeneration == generation else { return }
                        self.menuRegistered = true
                    } catch {
                        // Typed /status still works if command menu registration fails.
                        guard self.commandGeneration == generation else { return }
                    }
                }
                guard self.commandGeneration == generation else { return }
                let updates = try await TelegramAPI.updates(token: token, offset: self.commandOffset)
                guard self.commandGeneration == generation else { return }
                self.commandFailures = 0
                self.nextCommandAttempt = .distantPast
                if !self.commandStatus.isEmpty { self.commandStatus = "" }

                // Empty response acknowledges the previous batch. Avoid keeping an
                // old offset indefinitely (Telegram may randomize IDs after inactivity).
                if updates.isEmpty {
                    self.commandOffset = nil
                    return
                }
                for update in updates.sorted(by: { $0.update_id < $1.update_id }) {
                    guard self.commandGeneration == generation else { return }
                    if let offset = self.commandOffset, update.update_id < offset { continue }
                    self.commandOffset = update.update_id + 1
                    guard let message = update.message,
                          TelegramStatusCommand.matches(text: message.text, chatID: message.chat.id,
                              chatType: message.chat.type, authorizedChatID: chat,
                              botUsername: self.config.botUsername,
                              messageDate: message.date.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                              now: Date()) else { continue }
                    // A failed reply is not queued or retried with an outdated snapshot.
                    try await TelegramAPI.send(token: token, chat: chat, text: statusMessage(), parseMode: "HTML")
                }
            } catch {
                guard self.commandGeneration == generation else { return }
                let failure = error as? TelegramFailure
                self.commandFailures = min(5, self.commandFailures + 1)
                let backoff = min(300, 30 * pow(2, Double(self.commandFailures - 1)))
                self.nextCommandAttempt = Date().addingTimeInterval(max(backoff, failure?.retryDelay ?? 0))
                let message = "Status commands: " + (failure?.errorDescription ?? "Telegram request failed.")
                if self.commandStatus != message { self.commandStatus = message }
            }
        }
    }


    var config: TelegramConfig { store.config }
    var pendingCount: Int { store.queue.count }
    var confirmed: GridPresence? { store.snapshot.confirmed }
    var nativeEnabled: Bool { store.nativeEnabled ?? false }
    private var anyEnabled: Bool { config.enabled || nativeEnabled }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(NotificationStore.self, from: $0) } ?? NotificationStore()
        detector = GridEventDetector(snapshot: saved.snapshot)
        batteryDetector = BatteryAlertDetector(snapshot: saved.batterySnapshot ?? .init())
        nativeBatteryDetector = BatteryAlertDetector(snapshot: saved.nativeBatterySnapshot ??
            ((saved.nativeEnabled ?? false) ? saved.batterySnapshot : nil) ?? .init())
        var initial = saved
        if initial.config.nativeRoutes == nil {
            initial.config.nativeRoutes = (saved.nativeEnabled ?? false)
                ? NotificationRoutes(lost: saved.config.notifyLost, restored: saved.config.notifyRestored,
                                     warning: saved.config.warningEnabled, critical: saved.config.criticalEnabled)
                : NotificationRoutes()
        }
        initial.nativeBatterySnapshot = nativeBatteryDetector.snapshot
        initial.snapshot = detector.snapshot
        store = initial
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(store) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private func token(_ draft: String = "") throws -> String {
        let draft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty {
            try TelegramAPI.validate(token: draft)
            return draft
        }
        guard let saved = try savedToken() else { throw TelegramFailure.missingToken }
        return saved
    }

    private func savedToken() throws -> String? {
        if let cachedToken { return cachedToken }
        do {
            let record = try secretStore.loadOrMigrate {
                // Fresh installations do not query Keychain at all.
                guard !store.config.chatID.isEmpty else { return nil }
                if let migrationFailure { throw migrationFailure }
                do {
                    let legacy = try TelegramKeychain.read()
                    if let legacy { try TelegramAPI.validate(token: legacy) }
                    return legacy
                } catch {
                    // Do not repeatedly prompt after a denied migration. A new
                    // token can still be saved explicitly, or retry on relaunch.
                    migrationFailure = error
                    throw error
                }
            }
            if let saved = record.telegramBotToken {
                try TelegramAPI.validate(token: saved)
                cachedToken = saved
            }
            return record.telegramBotToken
        } catch let error as TelegramSecretStore.StorageError {
            throw TelegramFailure.localSecrets(error.localizedDescription)
        }
    }

    func hasSavedToken() throws -> Bool { try savedToken() != nil }

    private func saveToken(_ token: String?) throws {
        do {
            try secretStore.write(.init(telegramBotToken: token))
        } catch let error as TelegramSecretStore.StorageError {
            throw TelegramFailure.localSecrets(error.localizedDescription)
        }
        cachedToken = token
        migrationFailure = nil
    }

    func rememberBotUsername(_ username: String) {
        guard store.config.botUsername != username else { return }
        store.config.botUsername = username
        persist()
    }

    func bot(draftToken: String) async throws -> TelegramBot {
        try await TelegramAPI.bot(token: token(draftToken))
    }

    func privateChats(draftToken: String) async throws -> [TelegramPrivateChat] {
        discoveries += 1
        commandGeneration += 1
        defer { discoveries -= 1 }
        if let commandTask { await commandTask.value }
        return try await TelegramAPI.privateChats(token: token(draftToken))
    }

    func test(draftToken: String, chatID: String, reading: Reading?, stale: Bool) async throws {
        let resolved = try token(draftToken)
        let id = try TelegramAPI.chatID(chatID)
        let text = TelegramMessageFormatter.status(reading: reading, stale: stale,
                                                   warningPercent: config.warningPercent,
                                                   criticalPercent: config.criticalPercent)
        try await TelegramAPI.send(token: resolved, chat: id, text: text, parseMode: "HTML")
    }

    func configure(_ proposed: TelegramConfig, draftToken: String) throws {
        guard !sending else { throw TelegramFailure.deliveryInProgress }
        var config = proposed
        config.chatID = config.chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        config.confirmation = min(120, max(5, config.confirmation))
        config.batteryWarningPercent = min(95, max(5, config.warningPercent))
        config.batteryCriticalPercent = min(90, min(config.warningPercent - 1, max(1, config.criticalPercent)))
        let draft = draftToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.enabled || !config.chatID.isEmpty {
            config.chatID = String(try TelegramAPI.chatID(config.chatID))
        }
        if config.enabled || !draft.isEmpty { _ = try token(draft) }
        if !draft.isEmpty {
            try saveToken(draft)
        }
        if config.enabled != store.config.enabled || config.chatID != store.config.chatID || !draft.isEmpty {
            resetCommands()
        }
        let resetQueue = !config.enabled || !store.config.enabled ||
            config.chatID != store.config.chatID || !draft.isEmpty
        let thresholdsChanged = config.warningPercent != store.config.warningPercent ||
            config.criticalPercent != store.config.criticalPercent
        var next = store
        if !nativeEnabled && (!config.enabled || !store.config.enabled) {
            detector = GridEventDetector()
            batteryDetector = BatteryAlertDetector()
            nativeBatteryDetector = BatteryAlertDetector()
            next.stationID = ""
        } else if config.confirmation != store.config.confirmation {
            detector.interrupt()
        }
        if thresholdsChanged {
            var telegramSnapshot = batteryDetector.snapshot
            telegramSnapshot.warned = false
            telegramSnapshot.critical = false
            batteryDetector = BatteryAlertDetector(snapshot: telegramSnapshot)
            var localSnapshot = nativeBatteryDetector.snapshot
            localSnapshot.warned = false
            localSnapshot.critical = false
            nativeBatteryDetector = BatteryAlertDetector(snapshot: localSnapshot)
        }
        if resetQueue {
            next.queue.removeAll()
        } else {
            next.queue.removeAll { item in
                if let level = item.batteryLevel {
                    return (thresholdsChanged && level != .full) || !config.telegramRoutes.includes(level)
                }
                if let presence = item.presence {
                    return presence == .offline ? !config.notifyLost : !config.notifyRestored
                }
                return true
            }
        }
        next.snapshot = detector.snapshot
        next.batterySnapshot = batteryDetector.snapshot
        next.nativeBatterySnapshot = nativeBatteryDetector.snapshot
        next.config = config
        store = next
        persist()
        retry()
    }

    func removeCredentials() throws {
        guard !sending else { throw TelegramFailure.deliveryInProgress }
        // Keep an empty local record so the old Keychain token cannot be reimported.
        try saveToken(nil)
        resetCommands()
        // Removing Telegram credentials must not disable local notifications.
        var next = store
        next.config.enabled = false
        next.config.chatID = ""
        next.config.botUsername = nil
        next.queue.removeAll()
        if !nativeEnabled {
            detector = GridEventDetector()
            batteryDetector = BatteryAlertDetector()
            nativeBatteryDetector = BatteryAlertDetector()
            next.stationID = ""
            next.snapshot = detector.snapshot
            next.batterySnapshot = batteryDetector.snapshot
            next.nativeBatterySnapshot = nativeBatteryDetector.snapshot
        }
        store = next
        persist()
        retry()
    }

    func setNativeEnabled(_ enabled: Bool) {
        guard !nativeRequesting else { return }
        if !enabled {
            store.nativeEnabled = false
            nativeStatus = ""
            persist()
            return
        }
        nativeRequesting = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.nativeRequesting = false }
            do {
                let granted = try await self.native.requestPermission()
                if granted && !self.anyEnabled {
                    self.detector.interrupt()
                    self.updateSnapshot()
                }
                self.store.nativeEnabled = granted
                self.nativeStatus = granted ? "" : "Allow Bluetti Monitor notifications in System Settings."
                self.persist()
            } catch {
                self.nativeStatus = "Could not request notification permission: \(error.localizedDescription)"
            }
        }
    }

    func testNative(reading: Reading?, stale: Bool) {
        guard nativeEnabled else { return }
        sendNative(NativeMessageFormatter.status(reading: reading, stale: stale))
    }

    private func sendNative(_ message: NativeNotificationMessage) {
        guard nativeEnabled else { return }
        Task { @MainActor [weak self] in
            guard let self, self.nativeEnabled else { return }
            do {
                try await self.native.send(title: message.title, body: message.body, critical: message.critical)
                self.nativeStatus = ""
            } catch {
                self.nativeStatus = "macOS notification failed: \(error.localizedDescription)"
            }
        }
    }

    func interrupt() {
        guard anyEnabled else { return }
        detector.interrupt()
        updateSnapshot()
    }

    private func updateSnapshot() {
        if store.snapshot != detector.snapshot || store.batterySnapshot != batteryDetector.snapshot ||
            store.nativeBatterySnapshot != nativeBatteryDetector.snapshot {
            store.snapshot = detector.snapshot
            store.batterySnapshot = batteryDetector.snapshot
            store.nativeBatterySnapshot = nativeBatteryDetector.snapshot
            persist()
        }
    }

    private func enqueue(_ item: PendingTelegramMessage) {
        guard config.enabled else { return }
        var next = store
        if next.queue.count >= 100 { next.queue.remove(at: sending ? 1 : 0) }
        next.queue.append(item)
        next.snapshot = detector.snapshot
        next.batterySnapshot = batteryDetector.snapshot
        next.nativeBatterySnapshot = nativeBatteryDetector.snapshot
        store = next
        persist()
    }

    func observe(_ reading: Reading, stationID: String, interval: Double, activity: MenuBatteryActivity) {
        guard anyEnabled, !stationID.isEmpty else { return }
        if store.stationID != stationID {
            detector = GridEventDetector()
            batteryDetector = BatteryAlertDetector()
            nativeBatteryDetector = BatteryAlertDetector()
            store.stationID = stationID
            store.snapshot = detector.snapshot
            store.batterySnapshot = batteryDetector.snapshot
            store.nativeBatterySnapshot = nativeBatteryDetector.snapshot
            persist()
        }
        let event = detector.observe(voltage: reading.acInputVoltage, at: reading.updated,
                                     confirmation: config.confirmation,
                                     maxGap: max(10, interval * 3))
        if let event {
            let lost = event.presence == .offline
            if lost ? config.notifyLost : config.notifyRestored {
                enqueue(PendingTelegramMessage(presence: event.presence,
                    text: TelegramMessageFormatter.event(event, reading: reading),
                    parseMode: "HTML", observedAt: event.observedAt))
            }
            if lost ? config.localRoutes.lost : config.localRoutes.restored {
                sendNative(NativeMessageFormatter.event(event, reading: reading))
            }
        }
        // Missing power telemetry cannot establish discharging.
        let powerValid = [reading.acIn, reading.acOut].allSatisfy { $0?.isFinite == true } &&
            [reading.dcIn, reading.dcOut].allSatisfy { $0?.isFinite != false }
        let activity = powerValid ? activity : .idle
        let telegram = config.telegramRoutes
        let local = config.localRoutes
        if let level = batteryDetector.observe(soc: reading.soc, activity: activity,
                                               warning: config.warningPercent, critical: config.criticalPercent,
                                               warningEnabled: config.enabled && telegram.warning,
                                               criticalEnabled: config.enabled && telegram.critical,
                                               fullEnabled: config.enabled && telegram.full) {
            enqueue(PendingTelegramMessage(batteryLevel: level,
                                          text: TelegramMessageFormatter.battery(level, reading: reading),
                                          parseMode: "HTML", observedAt: reading.updated))
        }
        if let level = nativeBatteryDetector.observe(soc: reading.soc, activity: activity,
                                                     warning: config.warningPercent, critical: config.criticalPercent,
                                                     warningEnabled: nativeEnabled && local.warning,
                                                     criticalEnabled: nativeEnabled && local.critical,
                                                     fullEnabled: nativeEnabled && local.full) {
            sendNative(NativeMessageFormatter.battery(level, reading: reading))
        }
        updateSnapshot()
        pump()
    }

    func retry() {
        blocked = false
        failures = 0
        nextAttempt = .distantPast
        status = ""
        pump()
    }

    func pump() {
        guard config.enabled, !sending, !blocked, Date() >= nextAttempt,
              let item = store.queue.first else { return }
        sending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.sending = false }
            do {
                let token = try self.token()
                let chat = try TelegramAPI.chatID(self.config.chatID)
                let text = TelegramMessageFormatter.forDelivery(item.text, observedAt: item.observedAt)
                try await TelegramAPI.send(token: token, chat: chat, text: text, parseMode: item.parseMode)
                self.store.queue.removeAll { $0.id == item.id }
                self.persist()
                self.failures = 0
                self.nextAttempt = .distantPast
                self.status = "Last notification delivered."
            } catch {
                self.status = (error as? TelegramFailure)?.errorDescription ?? "Telegram delivery failed."
                if let delay = (error as? TelegramFailure)?.retryDelay {
                    self.failures = min(5, self.failures + 1)
                    let backoff = min(300, 30 * pow(2, Double(self.failures - 1)))
                    self.nextAttempt = Date().addingTimeInterval(max(delay, backoff))
                } else {
                    self.blocked = true
                }
            }
        }
    }
}
