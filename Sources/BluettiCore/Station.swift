// Power station state, built from parsed register values.

import Foundation

/// Usable battery capacity in Wh, for the rough time-to-full/empty estimate.
public let capacityWh: [String: Double] = [
    "AC2A": 204, "AC60": 403, "AC60P": 504, "AC70": 768, "AC70P": 864, "AC180": 1152, "AC180P": 1440,
    "AC200L": 2048, "AC200M": 2048, "AC200PL": 2048, "AC300": 3072, "AC500": 5120, "EB3A": 268,
    "EP500": 5100, "EP500P": 5100, "PR200V2": 2073.6, "E200V2": 2073.6, "Elite 200 V2": 2073.6,
]

public enum Eta: Equatable, Sendable {
    case toFull(minutes: Int)
    case toEmpty(minutes: Int)
    case charged
}

/// AC70P register 2020. All three modes verified on the fork author's AC70P.
public enum ChargingMode: UInt16, CaseIterable, Sendable {
    case standard = 0
    case silent = 1
    case turbo = 2

    public static let register = 2020

    public var title: String {
        switch self {
        case .standard: return "Standard"
        case .silent: return "Silent"
        case .turbo: return "Turbo"
        }
    }
}

/// Paired observations of the station's reported runtime and the app estimate.
/// Register 104 is verified on the author's AC70P during battery-only discharge.
public struct DischargeETAObservation: Codable, Equatable, Sendable {
    public let stationMinutes: Int
    public let calculatedMinutes: Int?
    public let calibrated: Bool?

    public init(stationMinutes: Int, calculatedMinutes: Int?, calibrated: Bool?) {
        self.stationMinutes = stationMinutes
        self.calculatedMinutes = calculatedMinutes
        self.calibrated = calibrated
    }

    public var differenceMinutes: Int? { calculatedMinutes.map { $0 - stationMinutes } }
    public var relativeDifference: Double? {
        guard stationMinutes > 0, let differenceMinutes else { return nil }
        return Double(differenceMinutes) / Double(stationMinutes)
    }
}

public struct Reading: Equatable, Sendable {
    public var model: String
    public var updated: Date
    public var soc: Double?
    public var acIn: Double?
    public var acInputVoltage: Double? = nil
    /// Raw AC70P register 2020; preserve unknown firmware values.
    public var chargingModeRaw: UInt16? = nil
    /// Raw AC70P runtime register, in tenths of an hour. Never changes the app ETA.
    public static let stationETARegister = 104
    public var stationETARaw: UInt16? = nil
    /// Optional station-specific calibration, attached by the app to live readings.
    public var dischargeCalibration: DischargeCalibration? = nil
    public var dcIn: Double?
    public var acOut: Double?
    public var dcOut: Double?
    public var acOn: Bool?
    public var dcOn: Bool?
    public var acMode: String?
    public var canSwitch: Set<Output>

    public var chargingMode: ChargingMode? {
        guard model == "AC70P", let chargingModeRaw else { return nil }
        return ChargingMode(rawValue: chargingModeRaw)
    }

    public var totalIn: Double { (acIn ?? 0) + (dcIn ?? 0) }
    public var totalOut: Double { (acOut ?? 0) + (dcOut ?? 0) }

    public init(model: String, updated: Date = Date(), soc: Double? = nil, acIn: Double? = nil, dcIn: Double? = nil,
                acOut: Double? = nil, dcOut: Double? = nil, acOn: Bool? = nil, dcOn: Bool? = nil,
                acMode: String? = nil, canSwitch: Set<Output> = []) {
        self.model = model
        self.updated = updated
        self.soc = soc
        self.acIn = acIn
        self.dcIn = dcIn
        self.acOut = acOut
        self.dcOut = dcOut
        self.acOn = acOn
        self.dcOn = dcOn
        self.acMode = acMode
        self.canSwitch = canSwitch
    }

    /// Builds a reading from parsed register values (field name -> value).
    public init(profile: DeviceProfile, values: [String: FieldValue], updated: Date = Date()) {
        self.init(
            model: profile.model,
            updated: updated,
            soc: values["total_battery_percent"]?.number,
            acIn: values["ac_input_power"]?.number,
            dcIn: values["dc_input_power"]?.number,
            acOut: values["ac_output_power"]?.number,
            dcOut: values["dc_output_power"]?.number,
            acOn: values["ctrl_ac"]?.flag ?? values["ac_output_on"]?.flag,
            dcOn: values["ctrl_dc"]?.flag ?? values["dc_output_on"]?.flag,
            acMode: values["ac_output_mode"]?.text,
            canSwitch: Set(profile.switches.keys))
    }

    public func isOn(_ output: Output) -> Bool? { output == .ac ? acOn : dcOn }

    /// Only interpret register 104 in the verified operating mode. The meaning
    /// during charging, bypass or idle has not been validated.
    public var canObserveStationDischargeETA: Bool {
        model == "AC70P" && acInputVoltage == 0 &&
        acIn != nil && dcIn != nil && acOut != nil && dcOut != nil &&
        totalIn == 0 && totalOut > 0
    }

    public var stationDischargeETA: DischargeETAObservation? {
        guard canObserveStationDischargeETA, let raw = stationETARaw,
              raw <= 990 else { return nil }
        let calculated: Int?
        if case .toEmpty(let minutes) = eta { calculated = minutes } else { calculated = nil }
        return DischargeETAObservation(stationMinutes: Int(raw) * 6,
                                       calculatedMinutes: calculated,
                                       calibrated: calculated == nil ? nil : calibratedDischargeRate != nil)
    }

    /// The rate actually eligible for the calibrated ETA, not merely a fitted model.
    public var calibratedDischargeRate: Double? {
        guard acIn != nil, acOut != nil, let soc, soc > 0,
              acInputVoltage == 0, totalIn == 0, totalOut > 0,
              let calibration = dischargeCalibration else { return nil }
        let rate = calibration.rate(at: totalOut)
        return rate.isFinite && rate > 0 ? rate : nil
    }

    /// Rough time to full or empty. Battery-only discharge may use a learned rate;
    /// the fallback and charging estimate ignore losses and charge tapering.
    public var eta: Eta? {
        guard let soc, let cap = capacityWh[model], acIn != nil, acOut != nil else { return nil }
        let net = totalIn - totalOut
        if soc >= 100 && totalIn > 0 { return .charged }
        // Small differences are measurement noise or grid passthrough, where the
        // grid feeds the load and the battery is idle.
        var minutes: Double
        if net > 30 && soc < 100 {
            minutes = (100 - soc) / 100 * cap / net * 60
            return minutes > 99 * 60 ? nil : .toFull(minutes: Int(minutes.rounded()))
        }
        // With confirmed AC loss and no input power, even a small load drains the battery.
        let batteryOnly = acInputVoltage == 0 && totalIn == 0 && totalOut > 0
        if soc > 0 && (net < -30 || (batteryOnly && net < 0)) {
            if let rate = calibratedDischargeRate {
                minutes = soc / rate * 60
            } else {
                minutes = soc / 100 * cap / -net * 60
            }
            return minutes > 99 * 60 ? nil : .toEmpty(minutes: Int(minutes.rounded()))
        }
        return nil
    }
}

public let acModeNames: [String: String] = [
    "STOP": "Off",
    "INVERTER_OUTPUT": "Inverter (from battery)",
    "BYPASS_OUTPUT_C": "Grid passthrough",
    "BYPASS_OUTPUT_D": "Grid passthrough",
    "LOAD_MATCHING": "Load matching",
]

public func formatPower(_ w: Double?) -> String {
    guard let w else { return "—" }
    if abs(w) >= 1000 {
        return String(format: w >= 10000 ? "%.0f kW" : "%.1f kW", w / 1000)
    }
    return "\(Int(w.rounded())) W"
}

public func formatMinutes(_ minutes: Int) -> String {
    if minutes < 60 { return "\(minutes) min" }
    let h = minutes / 60, m = minutes % 60
    return m > 0 ? "\(h) h \(m) min" : "\(h) h"
}
