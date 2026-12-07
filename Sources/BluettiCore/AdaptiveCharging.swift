import Foundation

/// Application policy, not a fourth station register value.
public struct AdaptiveChargingPolicy: Codable, Equatable, Sendable {
    public var turboStartSOC = 30
    public var turboStopSOC = 80
    public var turboStartVoltage = 215
    public var turboExitVoltage = 207
    public var silentBelowVoltage = 195
    public var stableSeconds = 120

    public init() {}

    public var isValid: Bool {
        (5...90).contains(turboStartSOC) &&
        (turboStartSOC + 5...100).contains(turboStopSOC) &&
        (160...225).contains(silentBelowVoltage) &&
        (silentBelowVoltage + 5...230).contains(turboExitVoltage) &&
        (turboExitVoltage + 5...245).contains(turboStartVoltage) &&
        (30...600).contains(stableSeconds)
    }
}

public struct AdaptiveChargingDecision: Equatable, Sendable {
    public let target: ChargingMode?
    public let status: String
}

/// One instance per active policy/monitor. No timers or I/O: only fresh
/// station readings can authorize a transition.
public struct AdaptiveChargingEngine: Sendable {
    private var candidate: ChargingMode?
    private var since: Date?
    private var last: Date?
    private var minimum = 0.0
    private var maximum = 0.0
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
              age >= 0, age <= maxGap,
              let v = reading.acInputVoltage, v.isFinite, v > 0 else {
            reset()
            return .init(target: nil, status: "Paused · waiting for fresh grid data")
        }
        let soc = reading.soc.flatMap { (0...100).contains($0) ? $0 : nil }
        let high = v > 253
        if v < Double(policy.silentBelowVoltage) {
            reset()
            return .init(target: current == .silent ? nil : .silent, status: "Low grid voltage · Silent")
        }
        if current == .turbo {
            reset()
            if high || v < Double(policy.turboExitVoltage) ||
                (soc.map { $0 >= Double(policy.turboStopSOC) } ?? false) {
                return .init(target: .standard, status: "Turbo limit reached · Standard")
            }
            return .init(target: nil, status: "Turbo · charging")
        }
        guard !high, let soc else {
            reset()
            return .init(target: nil, status: "Paused · voltage or battery data outside limits")
        }
        let target: ChargingMode
        if current == .silent, v >= Double(policy.silentBelowVoltage + 5) {
            target = .standard
        } else if current == .standard, soc <= Double(policy.turboStartSOC),
                  v >= Double(policy.turboStartVoltage) {
            target = .turbo
        } else {
            reset()
            return .init(target: nil, status: "\(current.title) · holding")
        }
        // Sparse polling cannot establish voltage stability.
        guard pollInterval <= 10 else {
            reset()
            return .init(target: nil, status: "Use an update interval of 10 s or less")
        }
        let time = reading.updated
        let gapOK = last.map { time > $0 && time.timeIntervalSince($0) <= maxGap } ?? false
        let spreadOK = max(maximum, v) - min(minimum, v) <= 10
        if candidate != target || !gapOK || !spreadOK {
            reset()
            candidate = target
            since = time
            minimum = v
            maximum = v
            samples = 1
        } else {
            minimum = min(minimum, v)
            maximum = max(maximum, v)
            samples += 1
        }
        last = time
        let elapsed = time.timeIntervalSince(since ?? time)
        if samples >= 3 && elapsed >= Double(policy.stableSeconds) {
            reset()
            return .init(target: target, status: "Stable grid · \(target.title)")
        }
        return .init(target: nil, status: "Waiting for stable grid · \(target.title)")
    }
}
