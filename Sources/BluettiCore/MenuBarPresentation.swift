import Foundation

public enum MenuPowerStyle: String, CaseIterable, Sendable {
    case priority = "Input first"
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
    case warning = "Warning icon only"
    case never = "Never"
}

public enum MenuPowerDirection: String, Equatable, Sendable {
    case input, output, neutral, both
}

public enum MenuPowerMarker: String, CaseIterable, Sendable {
    case none = "None"
    case sign = "+ / −"
    case arrow = "Arrows"
}

public enum MenuLayout: String, CaseIterable, Sendable {
    case stacked = "Two lines"
    case inline = "One line"
}

/// A measured zero means AC input is absent, not a voltage sag.
public func isAbnormalVoltage(_ value: Double?, low: Double, high: Double) -> Bool {
    guard let value, value.isFinite, value > 0 else { return false }
    return value < low || value > high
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

/// Compact visual state for the power-station glyph. Quantize the charge
/// into four bars so the icon does not redraw for every fractional change.
public struct StationIconState: Equatable, Sendable {
    public let bars: Int?
    public let charging: Bool

    public init(soc: Double?, charging: Bool) {
        if let soc, soc.isFinite {
            bars = soc <= 0 ? 0 : min(4, Int(ceil(min(soc, 100) / 25)))
        } else {
            bars = nil
        }
        self.charging = charging
    }
}

public struct MenuBarPresentation: Equatable, Sendable {
    public let stationIcon: StationIconState?
    public let symbol: String?
    public let text: String
    public let percent: String?
    public let power: String?
    public let extra: String?
    public let direction: MenuPowerDirection
    public let voltageWarning: Bool
    public let lowBattery: Bool

    public init(reading: Reading?, connected: Bool, activity: MenuBatteryActivity,
                showPower: Bool, showPercent: Bool, powerStyle: MenuPowerStyle,
                batteryIcon: MenuBatteryIcon, voltageStyle: MenuVoltageStyle,
                lowVoltage: Double, highVoltage: Double, showETA: Bool,
                marker: MenuPowerMarker = .none) {
        guard connected, let r = reading else {
            stationIcon = nil
            symbol = "exclamationmark.circle"
            text = "—"
            percent = nil
            power = nil
            extra = nil
            direction = .neutral
            voltageWarning = false
            lowBattery = false
            return
        }

        percent = showPercent ? r.soc.map { "\(Int($0.rounded()))%" } : nil
        lowBattery = (r.soc ?? 100) <= 20
        voltageWarning = voltageStyle == .warning &&
            isAbnormalVoltage(r.acInputVoltage, low: lowVoltage, high: highVoltage)
        var powerText: String?
        var flow: MenuPowerDirection = .neutral
        if showPower {
            switch powerStyle {
            case .priority:
                if r.totalIn > 0 {
                    powerText = Self.mark(formatPower(r.totalIn), direction: .input, marker: marker)
                    flow = .input
                } else if r.totalOut > 0 {
                    powerText = Self.mark(formatPower(r.totalOut), direction: .output, marker: marker)
                    flow = .output
                } else {
                    powerText = formatPower(0)
                }
            case .adaptive:
                if activity == .idle {
                    powerText = formatPower(r.totalOut)
                    flow = r.totalIn > 0 ? .input : r.totalOut > 0 ? .output : .neutral
                } else {
                    powerText = Self.signed(r.totalIn - r.totalOut)
                    flow = activity == .charging ? .input : .output
                }
            case .separate:
                powerText = "+\(Int(r.totalIn.rounded())) −\(Int(r.totalOut.rounded())) W"
                flow = .both
            case .load:
                powerText = formatPower(r.totalOut)
                flow = r.totalOut > 0 ? .output : .neutral
            case .net:
                let net = r.totalIn - r.totalOut
                powerText = Self.signed(net)
                flow = net > 0 ? .input : net < 0 ? .output : .neutral
            }
        }
        power = powerText
        direction = flow

        var extras: [String] = []
        if let v = r.acInputVoltage,
           voltageStyle == .always || (voltageStyle == .abnormal && (v < lowVoltage || v > highVoltage)) {
            extras.append("\(Int(v.rounded())) V")
        }
        if showETA, let eta = r.eta {
            switch eta {
            case .toFull(let m), .toEmpty(let m): extras.append(formatMinutes(m))
            case .charged: break
            }
        }
        extra = extras.isEmpty ? nil : extras.joined(separator: " · ")
        let parts = [percent, power, extra].compactMap { $0 }

        let showIcon = batteryIcon == .always || (batteryIcon == .active && activity != .idle)
        stationIcon = (showIcon || (parts.isEmpty && !voltageWarning))
            ? StationIconState(soc: r.soc, charging: activity == .charging)
            : nil
        symbol = nil
        text = parts.joined(separator: " · ")
    }

    private static func mark(_ text: String, direction: MenuPowerDirection, marker: MenuPowerMarker) -> String {
        switch marker {
        case .none: return text
        case .sign: return (direction == .input ? "+" : "−") + text
        case .arrow: return (direction == .input ? "↓" : "↑") + text
        }
    }

    private static func signed(_ net: Double) -> String {
        let magnitude = formatPower(abs(net))
        let rounded = Int(net.rounded())
        return rounded == 0 ? magnitude : (rounded > 0 ? "+" : "−") + magnitude
    }
}
