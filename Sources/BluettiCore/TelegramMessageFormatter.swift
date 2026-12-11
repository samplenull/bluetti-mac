import Foundation

/// Shared, unstyled telemetry for the two independent presentation formats.
enum NotificationText {
    static func model(_ reading: Reading?) -> String {
        guard let model = reading?.model.trimmingCharacters(in: .whitespacesAndNewlines),
              !model.isEmpty else { return "Bluetti" }
        return model
    }

    static func gridTitle(_ presence: GridPresence) -> String {
        presence == .offline ? "Input Lost" : "Input Restored"
    }

    static func batteryTitle(_ level: BatteryAlertLevel) -> String {
        switch level {
        case .warning: return "Low Battery"
        case .critical: return "Critical Battery"
        case .full: return "Fully Charged"
        }
    }

    static func battery(_ reading: Reading) -> String {
        guard let soc = reading.soc, soc.isFinite, (0...100).contains(soc) else { return "—" }
        return String(format: "%.0f%%", soc)
    }

    static func voltage(_ reading: Reading) -> String? {
        guard let v = reading.acInputVoltage, v.isFinite, v >= 0 else { return nil }
        return String(format: "%.1f V", v)
    }

    static func power(_ value: Double) -> String? {
        guard value.isFinite, value >= 0, value < Double(Int.max) else { return nil }
        return formatPower(value)
    }

    static func input(_ reading: Reading) -> String? {
        guard reading.acIn != nil || reading.dcIn != nil else { return nil }
        return power(reading.totalIn)
    }

    static func load(_ reading: Reading) -> String? {
        guard reading.acOut != nil || reading.dcOut != nil else { return nil }
        return power(reading.totalOut)
    }

    static func outage(_ event: GridEvent) -> String? {
        guard let seconds = event.observedOutageDuration, seconds.isFinite,
              seconds >= 0, seconds / 60 < Double(Int.max) else { return nil }
        let minutes = Int(seconds / 60)
        let duration = minutes == 0 ? "< 1 min" : formatMinutes(minutes)
        return (event.outageDurationEstimated ? "≈ " : "") + duration
    }

    static func eta(_ reading: Reading) -> Eta? {
        guard let soc = reading.soc, soc.isFinite, (0...100).contains(soc),
              reading.totalIn.isFinite, reading.totalOut.isFinite else { return nil }
        return reading.eta
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MMM · HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// Telegram's supported HTML subset. Dynamic text is escaped before insertion.
public enum TelegramMessageFormatter {
    public static func status(reading: Reading?, stale: Bool, test: Bool = true,
                              adaptive: Bool = false, warningPercent: Int = 30,
                              criticalPercent: Int = 10) -> String {
        let icon = statusIcon(reading, stale: stale, warningPercent: warningPercent,
                              criticalPercent: criticalPercent)
        var lines = [heading(icon, model: reading, event: test ? "Status · Test" : "Status")]
        guard let reading else { return (lines + ["Station data unavailable"]).joined(separator: "\n") }
        if stale && test {
            return (lines + ["Live data unavailable", "Last reading: \(escape(NotificationText.timestamp(reading.updated)))"]).joined(separator: "\n")
        }
        if !test {
            lines.append("")
            if stale { lines.append("\(bold("Last known data")) · Live data unavailable") }
        }
        let voltage = NotificationText.voltage(reading)
        if !test, let voltage, let raw = reading.acInputVoltage {
            lines.append("AC input: \(bold(raw == 0 ? "Offline" : "Online")) · \(bold(voltage))")
        } else {
            lines.append("AC input: \(bold(voltage ?? "Unknown"))")
        }
        lines.append(batteryLine(reading))
        lines.append(powerLine(reading, includeInput: true))
        if let eta = etaLine(reading) { lines.append(eta) }
        if !test {
            if let mode = reading.chargingMode {
                let label = !stale && adaptive ? "Adaptive · " + mode.title : mode.title
                lines.append("Charging mode: \(bold(label))")
            }
            lines.append("")
            lines.append("\(stale ? "Last reading" : "Updated") · \(escape(NotificationText.timestamp(reading.updated)))")
        }
        return lines.joined(separator: "\n")
    }

    public static func event(_ event: GridEvent, reading: Reading) -> String {
        let lost = event.presence == .offline
        var lines = [heading(lost ? "🔌" : "⚡", model: reading, event: NotificationText.gridTitle(event.presence))]
        if !lost {
            let duration = NotificationText.outage(event)
            let explanation = duration == nil ? " (start not observed)" :
                event.outageDurationEstimated ? " (monitoring gaps)" : ""
            lines.append("Outage: \(bold(duration ?? "Unknown"))\(explanation)")
            lines.append("Voltage: \(bold(NotificationText.voltage(reading) ?? "—"))")
        }
        lines.append("")
        lines.append(batteryLine(reading))
        lines.append(powerLine(reading, includeInput: !lost || reading.totalIn > 0))
        if let eta = etaLine(reading), !lost || NotificationText.eta(reading) != .charged { lines.append(eta) }
        return lines.joined(separator: "\n")
    }

    public static func battery(_ level: BatteryAlertLevel, reading: Reading) -> String {
        let icon = level == .full ? "🔋" : level == .critical ? "🚨" : "🪫"
        var lines = [heading(icon, model: reading, event: NotificationText.batteryTitle(level)), "",
                     batteryLine(reading)]
        if level != .full {
            lines.append(powerLine(reading, includeInput: reading.totalIn > 0))
            if let eta = etaLine(reading) { lines.append(eta) }
        }
        return lines.joined(separator: "\n")
    }

    /// Keep the original observation time for messages delivered after an outage.
    /// Old persisted queue entries already contain their original timestamp.
    public static func forDelivery(_ text: String, observedAt: Date?, now: Date = Date()) -> String {
        guard let observedAt, now.timeIntervalSince(observedAt) >= 60 else { return text }
        return text + "\n\nObserved: " + escape(NotificationText.timestamp(observedAt))
    }

    /// Reuse event icons, without treating unknown voltage as an outage.
    private static func statusIcon(_ reading: Reading?, stale: Bool,
                                   warningPercent: Int, criticalPercent: Int) -> String {
        guard !stale, let reading, let voltage = reading.acInputVoltage,
              voltage.isFinite, voltage >= 0 else { return "⚠️" }
        if voltage > 0 { return "⚡" }
        if let soc = reading.soc, soc.isFinite, (0...100).contains(soc) {
            if soc <= Double(criticalPercent) { return "🚨" }
            if soc <= Double(warningPercent) { return "🪫" }
        }
        return "🔋"
    }

    private static func heading(_ icon: String, model: Reading?, event: String) -> String {
        "\(icon) \(bold(NotificationText.model(model) + " · " + event))"
    }

    private static func batteryLine(_ reading: Reading) -> String {
        "Battery: \(bold(NotificationText.battery(reading)))"
    }

    private static func powerLine(_ reading: Reading, includeInput: Bool) -> String {
        let load = "Load: \(bold(NotificationText.load(reading) ?? "—"))"
        guard includeInput else { return load }
        return "Input: \(bold(NotificationText.input(reading) ?? "—")) · \(load)"
    }

    private static func etaLine(_ reading: Reading) -> String? {
        switch NotificationText.eta(reading) {
        case .toFull(let minutes): return "To full: \(bold("≈ " + formatMinutes(minutes)))"
        case .toEmpty(let minutes): return "Time left: \(bold("≈ " + formatMinutes(minutes)))"
        case .charged: return nil
        case nil: return nil
        }
    }

    private static func bold(_ value: String) -> String { "<b>\(escape(value))</b>" }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
