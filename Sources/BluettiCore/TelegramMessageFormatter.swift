import Foundation

/// Telegram's supported HTML subset. Dynamic text is escaped before insertion.
public enum TelegramMessageFormatter {
    // Semantic Unicode equivalents of the SF Symbols used in Settings.
    // Keep notification titles consistent across Telegram and macOS.
    private static func gridIcon(_ presence: GridPresence) -> String {
        presence == .offline ? "🔌" : "⚡"
    }

    private static func gridTitle(_ presence: GridPresence) -> String {
        presence == .offline ? "AC input lost" : "AC input restored"
    }

    private static func batteryIcon(_ level: BatteryAlertLevel) -> String {
        switch level {
        case .warning: return "🪫"
        case .critical: return "⚠️"
        case .full: return "🔋"
        }
    }

    public static func nativeGridTitle(_ presence: GridPresence) -> String {
        "\(gridIcon(presence)) \(gridTitle(presence))"
    }

    public static func nativeBatteryTitle(_ level: BatteryAlertLevel) -> String {
        "\(batteryIcon(level)) \(level.title)"
    }

    public static let nativeStatusTitle = "📊 Station status · Test"

    public static func status(reading: Reading?, stale: Bool, test: Bool = true,
                              adaptive: Bool = false) -> String {
        var lines = ["📊 <b>Station status</b>" + (test ? " · <i>Test</i>" : "")]
        guard let reading else {
            lines.append("Station data unavailable")
            return lines.joined(separator: "\n")
        }
        lines.append("<i>\(escape("Bluetti " + reading.model))</i>")
        lines.append("")
        if stale && test {
            lines.append("Live data unavailable")
            lines.append("<i>Last reading · \(escape(timestamp(reading.updated)))</i>")
        } else {
            if stale {
                lines.append("⚠️ <b>Last known data</b> · <i>Live data unavailable</i>")
                lines.append("")
            }
            lines.append(gridLine(reading.acInputVoltage))
            lines.append("")
            lines.append(contentsOf: details(reading))
            if !test {
                if let mode = reading.chargingMode {
                    let label = !stale && adaptive ? "Adaptive · " + mode.title : mode.title
                    lines.append("Charging mode: <b>\(escape(label))</b>")
                }
                lines.append("")
                let label = stale ? "Last reading" : "Updated"
                lines.append("<i>\(label) · \(escape(timestamp(reading.updated)))</i>")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func event(_ event: GridEvent, reading: Reading) -> String {
        let lost = event.presence == .offline
        var lines = ["\(gridIcon(event.presence)) <b>\(gridTitle(event.presence))</b>",
                     "<i>\(escape("Bluetti " + reading.model))</i>", ""]
        lines.append(gridLine(reading.acInputVoltage, showIcon: false))
        if !lost {
            let duration = event.observedOutageDuration.flatMap { seconds -> String? in
                guard seconds.isFinite, seconds >= 0,
                      seconds / 60 < Double(Int.max) else { return nil }
                let minutes = Int(seconds / 60)
                return minutes == 0 ? "less than 1 min" : formatMinutes(minutes)
            }
            if let duration {
                if event.outageDurationEstimated {
                    lines.append("Outage: <b>≈ \(escape(duration))</b> <i>(monitoring gaps)</i>")
                } else {
                    lines.append("Outage: <b>\(escape(duration))</b>")
                }
            } else {
                lines.append("Outage: <b>Unknown</b> <i>(start not observed)</i>")
            }
        }
        lines.append("")
        lines.append(contentsOf: details(reading))
        lines.append("")
        lines.append("<i>Observed · \(escape(timestamp(event.observedAt)))</i>")
        return lines.joined(separator: "\n")
    }

    public static func battery(_ level: BatteryAlertLevel, reading: Reading) -> String {
        let icon = batteryIcon(level)
        var lines = ["\(icon) <b>\(escape(level.title))</b>",
                     "<i>\(escape("Bluetti " + reading.model))</i>", ""]
        if level != .full { lines.append("Discharging") }
        lines.append(contentsOf: details(reading))
        lines.append("")
        lines.append("<i>Observed · \(escape(timestamp(reading.updated)))</i>")
        return lines.joined(separator: "\n")
    }

    /// Reuse the same event details for native notifications without Telegram HTML.
    public static func nativeBody(_ html: String) -> String {
        let body = html.split(separator: "\n", omittingEmptySubsequences: false).dropFirst().joined(separator: "\n")
        return body.replacingOccurrences(of: "<b>", with: "")
            .replacingOccurrences(of: "</b>", with: "")
            .replacingOccurrences(of: "<i>", with: "")
            .replacingOccurrences(of: "</i>", with: "")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func gridLine(_ voltage: Double?, showIcon: Bool = true) -> String {
        guard let voltage, voltage.isFinite, voltage >= 0 else {
            return "AC input: <b>Unknown</b>"
        }
        let value = escape(String(format: "%.1f V", voltage))
        let state = voltage == 0 ? "Offline" : "Online"
        let icon = gridIcon(voltage == 0 ? .offline : .online) + " "
        return (showIcon ? icon : "") + "AC input: <b>\(state)</b> · \(value)"
    }

    private static func details(_ reading: Reading) -> [String] {
        var lines: [String] = []
        let soc = reading.soc.flatMap { $0.isFinite ? String(format: "%.0f%%", $0) : nil } ?? "—"
        lines.append("🔋 Battery: <b>\(escape(soc))</b>")
        let input = reading.acIn == nil && reading.dcIn == nil ? nil : reading.totalIn
        let output = reading.acOut == nil && reading.dcOut == nil ? nil : reading.totalOut
        lines.append("⚡ Input: <b>\(escape(power(input)))</b> · Output: <b>\(escape(power(output)))</b>")
        switch reading.eta {
        case .toFull(let minutes):
            lines.append("⏳ To full: <b>≈ \(escape(formatMinutes(minutes)))</b>")
        case .toEmpty(let minutes):
            lines.append("⏳ Time left: <b>≈ \(escape(formatMinutes(minutes)))</b>")
        case .charged:
            lines.append("Fully charged")
        case nil: break
        }
        return lines
    }

    private static func power(_ value: Double?) -> String {
        guard let value, value.isFinite, abs(value) < Double(Int.max) else { return "—" }
        return formatPower(value)
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "dd MMM yyyy · HH:mm:ss ZZZZZ"
        return formatter.string(from: date)
    }

    private static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
