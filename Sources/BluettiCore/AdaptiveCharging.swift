import Foundation

/// Application policy, not a fourth station register value.
/// Adaptive uses only Standard and Turbo; Silent is a manual choice.
public struct AdaptiveChargingPolicy: Codable, Equatable, Sendable {
    public var turboStartSOC = 30
    public var turboStopSOC = 80
    public var minimumTurboVoltage = 190
    public var stableSeconds = 30

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case turboStartSOC, turboStopSOC, minimumTurboVoltage, stableSeconds
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        turboStartSOC = try values.decodeIfPresent(Int.self, forKey: .turboStartSOC) ?? 30
        turboStopSOC = try values.decodeIfPresent(Int.self, forKey: .turboStopSOC) ?? 80
        // Migrate the earlier multi-threshold prototype to the new defaults,
        // retaining the user's battery thresholds.
        if let voltage = try values.decodeIfPresent(Int.self, forKey: .minimumTurboVoltage) {
            minimumTurboVoltage = voltage
            stableSeconds = try values.decodeIfPresent(Int.self, forKey: .stableSeconds) ?? 30
        }
    }

    public var isValid: Bool {
        (5...90).contains(turboStartSOC) &&
        (10...100).contains(turboStopSOC) &&
        turboStopSOC >= turboStartSOC + 5 &&
        (160...245).contains(minimumTurboVoltage) &&
        (10...600).contains(stableSeconds)
    }
}

public struct AdaptiveChargingDecision: Equatable, Sendable {
    public let target: ChargingMode?
    public let status: String
}

/// No timers or I/O. Turbo requires consecutive fresh readings above the
/// configured voltage floor for the configured duration. Downshifts are immediate.
public struct AdaptiveChargingEngine: Sendable {
    private var since: Date?
    private var last: Date?
    private var samples = 0

    public init() {}

    public mutating func reset() {
        self = Self()
    }

    public mutating func evaluate(_ reading: Reading, policy: AdaptiveChargingPolicy,
                                  now: Date, pollInterval: Double) -> AdaptiveChargingDecision {
        let maxGap = min(15, max(6, pollInterval * 2.5))
        let age = now.timeIntervalSince(reading.updated)
        guard policy.isValid, reading.model == "AC70P", let current = reading.chargingMode,
              age >= 0, age <= maxGap else {
            reset()
            return .init(target: nil, status: "Waiting for fresh data")
        }
        let soc = reading.soc.flatMap { (0...100).contains($0) ? $0 : nil }
        let voltage = reading.acInputVoltage.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        if current == .turbo {
            reset()
            if let voltage, voltage < Double(policy.minimumTurboVoltage) {
                return .init(target: .standard, status: "Low grid voltage · Standard")
            }
            if let soc, soc >= Double(policy.turboStopSOC) {
                return .init(target: .standard, status: "Battery threshold reached · Standard")
            }
            guard voltage != nil, soc != nil else {
                return .init(target: nil, status: "Waiting for fresh data")
            }
            return .init(target: nil, status: "Turbo · holding")
        }
        guard let voltage, voltage > 0, let soc else {
            reset()
            return .init(target: nil, status: "Waiting for grid and battery data")
        }
        if current == .silent {
            reset()
            return .init(target: .standard, status: "Adaptive baseline · Standard")
        }
        guard soc <= Double(policy.turboStartSOC) else {
            reset()
            return .init(target: nil, status: "Standard · battery above Turbo threshold")
        }
        guard voltage >= Double(policy.minimumTurboVoltage) else {
            reset()
            return .init(target: nil, status: "Standard · grid below Turbo threshold")
        }
        guard pollInterval <= 10 else {
            reset()
            return .init(target: nil, status: "Use an update interval of 10 s or less")
        }
        let time = reading.updated
        if let last, time > last, time.timeIntervalSince(last) <= maxGap {
            samples += 1
        } else {
            reset()
            since = time
            samples = 1
        }
        last = time
        let elapsed = time.timeIntervalSince(since ?? time)
        if samples >= 3 && elapsed >= Double(policy.stableSeconds) {
            reset()
            return .init(target: .turbo, status: "Grid ready · Turbo")
        }
        return .init(target: nil, status: "Waiting for grid · \(max(0, Int(ceil(Double(policy.stableSeconds) - elapsed)))) s")
    }
}


/// Rate-limits repeated unconfirmed writes without disabling the user's policy.
/// A failed Turbo command never delays a downshift to Standard.
public struct AdaptiveWriteRetry: Sendable {
    private var failedTarget: ChargingMode?
    private var failures = 0
    private var retryAt = Date.distantPast

    public init() {}

    public mutating func reset() { self = Self() }

    public mutating func observe(_ actual: ChargingMode?) {
        if let actual, actual == failedTarget { reset() }
    }

    public func remaining(for target: ChargingMode, now: Date) -> TimeInterval {
        guard target == failedTarget else { return 0 }
        return max(0, retryAt.timeIntervalSince(now))
    }

    public mutating func recordFailure(for target: ChargingMode, now: Date) {
        if failedTarget != target { reset() }
        failedTarget = target
        failures = min(5, failures + 1)
        retryAt = now.addingTimeInterval(min(30, pow(2, Double(failures))))
    }
}
