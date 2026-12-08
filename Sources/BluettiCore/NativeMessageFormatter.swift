import Foundation

public struct NativeNotificationMessage: Equatable, Sendable {
    public let title: String
    public let body: String
    public let critical: Bool
}

/// A short, plain-text format tailored to macOS notification banners.
public enum NativeMessageFormatter {
    public static func status(reading: Reading?, stale: Bool) -> NativeNotificationMessage {
        let title = heading(reading, "Status · Test")
        guard let reading else { return message(title, ["Station data unavailable"]) }
        guard !stale else { return message(title, ["Live data unavailable"]) }
        let grid = NotificationText.voltage(reading).map { "AC \($0)" } ?? "AC unknown"
        return message(title, [
            "\(grid) · Battery \(NotificationText.battery(reading))",
            powerSummary(reading, includeInput: true)
        ])
    }

    public static func event(_ event: GridEvent, reading: Reading) -> NativeNotificationMessage {
        let title = heading(reading, NotificationText.gridTitle(event.presence))
        let battery = "Battery \(NotificationText.battery(reading))"
        if event.presence == .offline {
            return message(title, [
                joined([battery, load(reading)]),
                runtime(reading) ?? ""
            ])
        }
        let duration = NotificationText.outage(event).map { "Outage \($0)" } ?? "Outage unknown"
        return message(title, [
            joined([NotificationText.voltage(reading), duration]),
            joined([battery, runtime(reading) ?? input(reading)])
        ])
    }

    public static func battery(_ level: BatteryAlertLevel, reading: Reading) -> NativeNotificationMessage {
        let prefix = level == .critical ? "🚨 " : level == .warning ? "🪫 " : ""
        let title = prefix + heading(reading, NotificationText.batteryTitle(level))
        let percent = NotificationText.battery(reading)
        if level == .full { return message(title, ["Battery \(percent)"]) }
        return message(title, [
            joined(["\(percent) remaining", runtime(reading)]),
            powerSummary(reading, includeInput: reading.totalIn > 0)
        ], critical: level == .critical)
    }

    private static func heading(_ reading: Reading?, _ event: String) -> String {
        "\(NotificationText.model(reading)) · \(event)"
    }

    private static func input(_ reading: Reading) -> String? {
        NotificationText.input(reading).map { "Input \($0)" }
    }

    private static func load(_ reading: Reading) -> String? {
        NotificationText.load(reading).map { "Load \($0)" }
    }

    private static func powerSummary(_ reading: Reading, includeInput: Bool) -> String {
        joined([includeInput ? input(reading) : nil, load(reading)])
    }

    private static func runtime(_ reading: Reading) -> String? {
        switch NotificationText.eta(reading) {
        case .toFull(let minutes): return "≈ \(formatMinutes(minutes)) to full"
        case .toEmpty(let minutes): return "≈ \(formatMinutes(minutes)) left"
        default: return nil
        }
    }

    private static func joined(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func message(_ title: String, _ lines: [String],
                                critical: Bool = false) -> NativeNotificationMessage {
        NativeNotificationMessage(title: title, body: lines.filter { !$0.isEmpty }.joined(separator: "\n"),
                                  critical: critical)
    }
}
