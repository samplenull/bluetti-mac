import BluettiCore
import Combine
import Foundation

struct TelegramConfig: Codable, Equatable {
    var enabled = false
    var chatID = ""
    var notifyLost = true
    var notifyRestored = true
    var confirmation: Double = 15
}

private struct PendingTelegramMessage: Codable {
    var id = UUID()
    let presence: GridPresence
    let text: String
}

private struct NotificationStore: Codable {
    var config = TelegramConfig()
    var stationID = ""
    var snapshot = GridEventDetector.Snapshot()
    var queue: [PendingTelegramMessage] = []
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
    private var cachedToken: String?
    private var nextAttempt = Date.distantPast
    private var failures = 0

    var config: TelegramConfig { store.config }
    var pendingCount: Int { store.queue.count }
    var confirmed: GridPresence? { store.snapshot.confirmed }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(NotificationStore.self, from: $0) } ?? NotificationStore()
        detector = GridEventDetector(snapshot: saved.snapshot)
        var initial = saved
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
        if let cachedToken { return cachedToken }
        guard let saved = try TelegramKeychain.read() else { throw TelegramFailure.missingToken }
        try TelegramAPI.validate(token: saved)
        cachedToken = saved
        return saved
    }

    func bot(draftToken: String) async throws -> TelegramBot {
        try await TelegramAPI.bot(token: token(draftToken))
    }

    func privateChats(draftToken: String) async throws -> [TelegramPrivateChat] {
        try await TelegramAPI.privateChats(token: token(draftToken))
    }

    func test(draftToken: String, chatID: String, reading: Reading?, stale: Bool) async throws {
        let resolved = try token(draftToken)
        let id = try TelegramAPI.chatID(chatID)
        var lines = ["Bluetti Monitor · Status (test)"]
        if let reading {
            lines.append("Station: Bluetti \(reading.model)")
            if stale {
                lines.append("Live data unavailable. Last reading: \(Self.timestamp(reading.updated))")
            } else {
                lines.append("AC input: " + (reading.acInputVoltage.map { $0 == 0 ? "Absent" : "Present" } ?? "Unknown"))
                lines.append(contentsOf: Self.details(reading))
            }
        } else {
            lines.append("Station data unavailable.")
        }
        try await TelegramAPI.send(token: resolved, chat: id, text: lines.joined(separator: "\n"))
    }

    func configure(_ proposed: TelegramConfig, draftToken: String) throws {
        guard !sending else { throw TelegramFailure.deliveryInProgress }
        var config = proposed
        config.chatID = config.chatID.trimmingCharacters(in: .whitespacesAndNewlines)
        config.confirmation = min(120, max(5, config.confirmation))
        let draft = draftToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.enabled || !config.chatID.isEmpty {
            config.chatID = String(try TelegramAPI.chatID(config.chatID))
        }
        if config.enabled || !draft.isEmpty { _ = try token(draft) }
        if !draft.isEmpty {
            try TelegramKeychain.write(draft)
            cachedToken = draft
        }
        let reset = !config.enabled || !store.config.enabled ||
            config.chatID != store.config.chatID || !draft.isEmpty
        var next = store
        if reset {
            detector = GridEventDetector()
            next.stationID = ""
            next.queue.removeAll()
        } else {
            if config.confirmation != store.config.confirmation { detector.interrupt() }
            next.queue.removeAll { item in
                item.presence == .offline ? !config.notifyLost : !config.notifyRestored
            }
        }
        next.snapshot = detector.snapshot
        next.config = config
        store = next
        persist()
        retry()
    }

    func removeCredentials() throws {
        guard !sending else { throw TelegramFailure.deliveryInProgress }
        try TelegramKeychain.remove()
        cachedToken = nil
        detector = GridEventDetector()
        store = NotificationStore()
        persist()
        retry()
    }

    func interrupt() {
        guard config.enabled else { return }
        detector.interrupt()
        updateSnapshot()
    }

    private func updateSnapshot() {
        if store.snapshot != detector.snapshot {
            store.snapshot = detector.snapshot
            persist()
        }
    }

    func observe(_ reading: Reading, stationID: String, interval: Double) {
        guard config.enabled, !stationID.isEmpty else { return }
        if store.stationID != stationID {
            detector = GridEventDetector()
            store.stationID = stationID
            store.snapshot = detector.snapshot
            persist()
        }
        let event = detector.observe(voltage: reading.acInputVoltage, at: reading.updated,
                                     confirmation: config.confirmation,
                                     maxGap: max(10, interval * 3))
        if let event, (event.presence == .offline ? config.notifyLost : config.notifyRestored) {
            let item = PendingTelegramMessage(presence: event.presence,
                                              text: message(event, reading: reading))
            var next = store
            if next.queue.count >= 100 { next.queue.remove(at: sending ? 1 : 0) }
            next.queue.append(item)
            next.snapshot = detector.snapshot
            store = next
            persist()
        } else {
            updateSnapshot()
        }
        pump()
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZZ"
        return formatter.string(from: date)
    }

    private static func details(_ reading: Reading) -> [String] {
        var lines = ["Voltage: " + (reading.acInputVoltage.map { String(format: "%.1f V", $0) } ?? "Unknown")]
        if let soc = reading.soc, soc.isFinite {
            lines.append(String(format: "Battery: %.0f%%", soc))
        }
        lines.append("Input: " + formatPower(reading.acIn == nil && reading.dcIn == nil ? nil : reading.totalIn))
        lines.append("Output: " + formatPower(reading.acOut == nil && reading.dcOut == nil ? nil : reading.totalOut))
        switch reading.eta {
        case .toFull(let minutes): lines.append("Estimated time to full: " + formatMinutes(minutes))
        case .toEmpty(let minutes): lines.append("Estimated runtime: " + formatMinutes(minutes))
        case .charged: lines.append("Fully charged")
        case nil: break
        }
        return lines
    }

    private func message(_ event: GridEvent, reading: Reading) -> String {
        let lost = event.presence == .offline
        var lines = [lost ? "🔴 AC input lost" : "🟢 AC input restored",
                     "Station: Bluetti \(reading.model)",
                     "Observed: \(Self.timestamp(event.observedAt))"]
        lines.append(contentsOf: Self.details(reading))
        if !lost {
            if let duration = event.observedOutageDuration {
                let minutes = Int(duration / 60)
                lines.append("Observed outage: " + (minutes == 0 ? "less than 1 min" : formatMinutes(minutes)))
            } else {
                lines.append("Outage duration: unknown")
            }
        }
        return lines.joined(separator: "\n")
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
                try await TelegramAPI.send(token: token, chat: chat, text: item.text)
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
