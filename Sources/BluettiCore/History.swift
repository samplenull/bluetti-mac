// Power, battery and voltage history: raw readings for one hour,
// one-minute summaries for seven days.

import Foundation

/// AC70P can report a small residual AC input voltage with no mains input.
/// This device-specific noise floor is independent of user-defined sag limits.
public let ac70pVoltageNoiseFloor: Double = 2

public func normalizeAC70PInputVoltage(_ voltage: Double) -> Double {
    guard voltage.isFinite, voltage >= 0 else { return voltage }
    return voltage < ac70pVoltageNoiseFloor ? 0 : voltage
}

/// Zero represents absent AC input; nil means no voltage telemetry.
/// Positive samples alone contribute to online min/max/mean.
public struct VoltageSummary: Codable, Equatable, Sendable {
    public private(set) var onlineCount = 0
    public private(set) var zeroCount = 0
    public private(set) var sum = 0.0
    public private(set) var minimum: Double?
    public private(set) var maximum: Double?

    public var count: Int { onlineCount + zeroCount }
    public var average: Double? { onlineCount > 0 ? sum / Double(onlineCount) : nil }
    public var plotMinimum: Double? { zeroCount > 0 ? 0 : minimum }
    public var plotMaximum: Double? { maximum ?? (zeroCount > 0 ? 0 : nil) }
    public var plotAverage: Double? { average ?? (zeroCount > 0 ? 0 : nil) }

    public init() {}

    public init?(sample: Double?) {
        guard let sample, sample.isFinite, sample >= 0 else { return nil }
        if sample == 0 {
            zeroCount = 1
        } else {
            onlineCount = 1
            sum = sample
            minimum = sample
            maximum = sample
        }
    }

    /// Normalize only summaries entirely below the noise floor. Mixed
    /// historical aggregates cannot be reconstructed from min/max/sum.
    fileprivate mutating func normalizeLegacyAC70PNoise() {
        guard onlineCount > 0, let maximum, maximum < ac70pVoltageNoiseFloor else { return }
        zeroCount += onlineCount
        onlineCount = 0
        sum = 0
        minimum = nil
        self.maximum = nil
    }

    public mutating func merge(_ other: VoltageSummary) {
        onlineCount += other.onlineCount
        zeroCount += other.zeroCount
        sum += other.sum
        if let v = other.minimum { minimum = min(minimum ?? v, v) }
        if let v = other.maximum { maximum = max(maximum ?? v, v) }
    }
}

public struct HistoryPoint: Codable, Equatable, Sendable {
    public var t: Double // unix seconds
    public var input: Double
    public var output: Double
    public var soc: Double
    public var voltage: VoltageSummary?
    /// Paired estimates at the sample timestamp (last sample for minute buckets).
    public var dischargeETA: DischargeETAObservation?

    public init(t: Double, input: Double, output: Double, soc: Double,
                voltage: VoltageSummary? = nil, dischargeETA: DischargeETAObservation? = nil) {
        self.t = t
        self.input = input
        self.output = output
        self.soc = soc
        self.voltage = voltage
        self.dischargeETA = dischargeETA
    }
}

public struct History: Codable, Sendable {
    public static let rawKeep: Double = 3600
    public static let minutesKeep: Double = 7 * 24 * 3600

    public var device = ""
    public private(set) var raw: [HistoryPoint] = []
    public private(set) var minutes: [HistoryPoint] = []
    private var bucket: Bucket?
    private var last: Double = 0

    private struct Bucket: Codable, Sendable {
        var minute: Double
        var n = 0
        var input = 0.0
        var output = 0.0
        var soc = 0.0
        var voltage: VoltageSummary?
        var lastSample: Double?
        var dischargeETA: DischargeETAObservation?

        var point: HistoryPoint {
            HistoryPoint(t: lastSample ?? minute + 30, input: input / Double(n),
                         output: output / Double(n), soc: soc, voltage: voltage,
                         dischargeETA: dischargeETA)
        }
    }

    public init() {}

    /// A different station starts a fresh history.
    public mutating func setDevice(_ id: String) {
        if !id.isEmpty && !device.isEmpty && id != device { clear() }
        if !id.isEmpty { device = id }
    }

    public mutating func clear() {
        raw = []
        minutes = []
        bucket = nil
        last = 0
    }

    @discardableResult
    public mutating func add(t: Double, input: Double, output: Double, soc: Double,
                             acInputVoltage: Double? = nil) -> Bool {
        guard t > last else { return false }
        last = t
        let voltage = VoltageSummary(sample: acInputVoltage)
        raw.append(HistoryPoint(t: t, input: input, output: output, soc: soc, voltage: voltage))
        raw.removeAll { $0.t < t - Self.rawKeep }

        let minute = (t / 60).rounded(.down) * 60
        if let b = bucket, b.minute != minute { flush() }
        // Also expire old minutes immediately after a long monitoring gap.
        if let first = minutes.first, first.t < t - Self.minutesKeep {
            minutes.removeAll { $0.t < t - Self.minutesKeep }
        }
        var b = bucket ?? Bucket(minute: minute)
        b.n += 1
        b.input += input
        b.output += output
        b.soc = soc
        b.lastSample = t
        b.dischargeETA = nil // Never carry a previous sample's estimate forward.
        if let voltage {
            var summary = b.voltage ?? VoltageSummary()
            summary.merge(voltage)
            b.voltage = summary
        }
        bucket = b
        return true
    }

    /// Attach diagnostics after adding telemetry and fitting the current model.
    /// An out-of-order or duplicate sample must not modify another observation.
    public mutating func attachDischargeETA(_ observation: DischargeETAObservation?, at t: Double) {
        guard t == last, raw.last?.t == t, bucket?.lastSample == t else { return }
        raw[raw.count - 1].dischargeETA = observation
        bucket?.dischargeETA = observation
    }

    private mutating func flush() {
        guard let b = bucket else { return }
        bucket = nil
        minutes.append(b.point)
        minutes.removeAll { $0.t < b.minute - Self.minutesKeep }
    }

    /// Points of the last `range` seconds, oldest first.
    public func points(range: Double, now: Double) -> [HistoryPoint] {
        let from = now - range
        if range <= Self.rawKeep { return raw.filter { $0.t >= from && $0.t <= now } }
        var pts = minutes.filter { $0.t >= from && $0.t <= now }
        if let b = bucket, b.n > 0, b.point.t >= from, b.point.t <= now { pts.append(b.point) }
        return pts
    }

    /// Migrate residual readings already saved by older AC70P builds.
    /// Idempotent; other models and missing telemetry are untouched.
    public mutating func normalizeLegacyAC70PNoise() {
        for i in raw.indices { raw[i].voltage?.normalizeLegacyAC70PNoise() }
        for i in minutes.indices { minutes[i].voltage?.normalizeLegacyAC70PNoise() }
        bucket?.voltage?.normalizeLegacyAC70PNoise()
    }

    /// Drops points that fell out of the kept windows (after loading from disk).
    public mutating func trim(now: Double) {
        raw.removeAll { $0.t < now - Self.rawKeep }
        minutes.removeAll { $0.t < now - Self.minutesKeep }
        if let b = bucket, b.point.t < now - Self.minutesKeep { bucket = nil }
        last = max(raw.last?.t ?? 0, minutes.last?.t ?? 0, bucket?.point.t ?? 0)
    }
}

/// Splits points into runs without gaps (the station was off or out of range).
public func historyRuns(_ pts: [HistoryPoint]) -> [[HistoryPoint]] {
    guard pts.count > 1 else { return pts.isEmpty ? [] : [pts] }
    let dts = zip(pts.dropFirst(), pts).map { $0.t - $1.t }.sorted()
    let gap = max(90, 3 * dts[dts.count / 2])
    var out: [[HistoryPoint]] = [[pts[0]]]
    for (prev, p) in zip(pts, pts.dropFirst()) {
        if p.t - prev.t > gap { out.append([]) }
        out[out.count - 1].append(p)
    }
    return out
}

/// A round axis maximum (W) above `v`.
public func niceMax(_ v: Double) -> Double {
    let m = max(v, 50) * 1.1
    let p = pow(10, (log10(m)).rounded(.down))
    for f in [1, 2, 2.5, 5, 10] where f * p >= m { return f * p }
    return 10 * p
}

/// Averages consecutive points so a chart draws at most about `maxPoints`.
public func downsample(_ pts: [HistoryPoint], maxPoints: Int) -> [HistoryPoint] {
    guard pts.count > maxPoints, maxPoints > 0 else { return pts }
    let size = Int((Double(pts.count) / Double(maxPoints)).rounded(.up))
    return stride(from: 0, to: pts.count, by: size).map { start in
        let chunk = pts[start..<min(start + size, pts.count)]
        let n = Double(chunk.count)
        let voltage = summarizeVoltage(chunk)
        return HistoryPoint(t: chunk.map(\.t).reduce(0, +) / n,
                            input: chunk.map(\.input).reduce(0, +) / n,
                            output: chunk.map(\.output).reduce(0, +) / n,
                            soc: chunk.last!.soc, voltage: voltage)
    }
}

/// Missing telemetry breaks a run. Fully zero, mixed and online-only summaries
/// are kept apart so thinning cannot average outages into ordinary voltage.
public func voltageRuns(_ pts: [HistoryPoint], maxGap: Double) -> [[HistoryPoint]] {
    var out: [[HistoryPoint]] = []
    var run: [HistoryPoint] = []
    func kind(_ v: VoltageSummary) -> Int {
        v.onlineCount == 0 ? 0 : v.zeroCount > 0 ? 1 : 2
    }
    for p in pts {
        guard let v = p.voltage, v.count > 0 else {
            if !run.isEmpty { out.append(run); run = [] }
            continue
        }
        if let prev = run.last, let pv = prev.voltage,
           p.t - prev.t > maxGap || kind(pv) != kind(v) {
            out.append(run)
            run = []
        }
        run.append(p)
    }
    if !run.isEmpty { out.append(run) }
    return out
}

public func summarizeVoltage<S: Sequence>(_ pts: S) -> VoltageSummary? where S.Element == HistoryPoint {
    var result = VoltageSummary()
    for p in pts {
        if let v = p.voltage { result.merge(v) }
    }
    return result.count > 0 ? result : nil
}
