import Foundation

public enum MenuPowerStyle: String, CaseIterable, Sendable {
    case adaptive = "Adaptive"
    case separate = "Input / Output"
    case load = "Load only"
    case net = "Net power"
}

public enum MenuBatteryIcon: String, CaseIterable, Sendable {
    case active = "When charging or discharging"
    case always = "Always"
    case never = "Never"
}

public enum MenuVoltageStyle: String, CaseIterable, Sendable {
    case always = "Always"
    case abnormal = "Outside limits"
    case never = "Never"
}

/// Estimated battery activity, not a BMS-reported state. Hysteresis avoids
/// alternating between idle and active near a single threshold.
public enum MenuBatteryActivity: Equatable, Sendable {
    case idle, charging, discharging

    public static func next(previous: Self, reading: Reading) -> Self {
        guard reading.soc != nil, reading.acIn != nil, reading.acOut != nil else { return .idle }
        let net = reading.totalIn - reading.totalOut
        let chargingThreshold = previous == .charging ? 15.0 : 30.0
        let dischargingThreshold = previous == .discharging ? 15.0 : 30.0
        if (reading.soc ?? 100) < 100, net >= chargingThreshold { return .charging }
        if net <= -dischargingThreshold ||
            (reading.acInputVoltage == 0 && reading.totalIn == 0 && reading.totalOut > 0) {
            return .discharging
        }
        return .idle
    }
}

public struct MenuBarPresentation: Equatable, Sendable {
    public let symbol: String?
    public let text: String

    public init(reading: Reading?, connected: Bool, activity: MenuBatteryActivity,
                showPower: Bool, showPercent: Bool, powerStyle: MenuPowerStyle,
                batteryIcon: MenuBatteryIcon, voltageStyle: MenuVoltageStyle,
                lowVoltage: Double, highVoltage: Double, showETA: Bool) {
        guard connected, let r = reading else {
            symbol = "exclamationmark.circle"
            text = "—"
            return
        }

        var parts: [String] = []
        if showPercent, let soc = r.soc { parts.append("\(Int(soc.rounded()))%") }
        if showPower {
            switch powerStyle {
            case .adaptive:
                if activity == .idle {
                    parts.append(formatPower(r.totalOut))
                } else {
                    parts.append(Self.signed(r.totalIn - r.totalOut))
                }
            case .separate:
                parts.append("+\(Int(r.totalIn.rounded())) −\(Int(r.totalOut.rounded())) W")
            case .load:
                parts.append(formatPower(r.totalOut))
            case .net:
                parts.append(Self.signed(r.totalIn - r.totalOut))
            }
        }
        if let v = r.acInputVoltage,
           voltageStyle == .always || (voltageStyle == .abnormal && (v < lowVoltage || v > highVoltage)) {
            parts.append("\(Int(v.rounded())) V")
        }
        if showETA, let eta = r.eta {
            switch eta {
            case .toFull(let m), .toEmpty(let m): parts.append("~" + formatMinutes(m))
            case .charged: break
            }
        }

        var icon: String?
        if batteryIcon == .always || (batteryIcon == .active && activity != .idle) {
            if activity == .charging {
                icon = "battery.100percent.bolt"
            } else {
                switch r.soc ?? 0 {
                case 88...: icon = "battery.100percent"
                case 63..<88: icon = "battery.75percent"
                case 38..<63: icon = "battery.50percent"
                case 13..<38: icon = "battery.25percent"
                default: icon = "battery.0percent"
                }
            }
        }
        symbol = icon ?? (parts.isEmpty ? "bolt.batteryblock" : nil)
        text = parts.joined(separator: " · ")
    }

    private static func signed(_ net: Double) -> String {
        let magnitude = formatPower(abs(net))
        let rounded = Int(net.rounded())
        return rounded == 0 ? magnitude : (rounded > 0 ? "+" : "−") + magnitude
    }
}
