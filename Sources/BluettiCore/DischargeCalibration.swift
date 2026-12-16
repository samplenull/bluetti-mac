import Foundation

/// Effective discharge rate in percentage points per hour, learned from the
/// station's reported SoC and output power. Not a measurement of battery current.
public struct DischargeCalibration: Equatable, Sendable {
    public let intercept: Double
    public let slope: Double

    public enum Outcome: String, Equatable, Sendable {
        case accepted = "Accepted"
        case invalidCapacity = "Invalid battery capacity"
        case insufficientWindows = "Fewer than 12 discharge windows"
        case insufficientRuns = "Fewer than 3 independent runs"
        case insufficientLoadSpan = "Load span below 30 W"
        case implausibleCoefficients = "Full-fit coefficients outside allowed bounds"
        case unstableHeldOutFit = "Held-out fit has insufficient load variation"
        case implausibleHeldOutFit = "Held-out coefficients outside allowed bounds"
        case noImprovement = "Held-out error did not improve"
    }

    public struct Report: Equatable, Sendable {
        public fileprivate(set) var outcome: Outcome = .invalidCapacity
        public fileprivate(set) var windowCount = 0
        public fileprivate(set) var runCount = 0
        public fileprivate(set) var minimumPower: Double?
        public fileprivate(set) var maximumPower: Double?
        public fileprivate(set) var candidate: DischargeCalibration?
        public fileprivate(set) var rejectedFold: DischargeCalibration?
        public fileprivate(set) var rejectedRun: Int?
        /// Mean relative rate errors, expressed as fractions (0.1 = 10%).
        public fileprivate(set) var baselineError: Double?
        public fileprivate(set) var calibratedError: Double?

        public var model: DischargeCalibration? {
            outcome == .accepted ? candidate : nil
        }
    }

    private struct Window {
        let run: Int
        let power: Double
        let rate: Double
    }

    /// Non-overlapping windows between observed SoC transitions. Minute points
    /// contain the last SoC and mean output power of their respective minute.
    public static func fit(points: [HistoryPoint], capacity: Double) -> Self? {
        evaluate(points: points, capacity: capacity).model
    }

    /// Same fit as fit(), retaining evidence for the dashboard even when rejected.
    public static func evaluate(points: [HistoryPoint], capacity: Double) -> Report {
        var report = Report()
        guard capacity.isFinite, capacity > 0 else { return report }
        var windows: [Window] = []
        var previous: HistoryPoint?
        var start: HistoryPoint?
        var energy = 0.0
        var run = 0

        for point in points {
            guard point.t.isFinite, point.soc.isFinite, point.soc > 0, point.soc < 100,
                  point.output.isFinite, point.output >= 0, point.input == 0,
                  let voltage = point.voltage, voltage.onlineCount == 0,
                  voltage.zeroCount > 0 else {
                previous = nil
                start = nil
                energy = 0
                continue
            }
            guard let prev = previous, point.t > prev.t, point.t - prev.t <= 90,
                  point.soc <= prev.soc else {
                run += 1
                previous = point
                start = nil
                energy = 0
                continue
            }
            previous = point
            if start != nil {
                energy += point.output * (point.t - prev.t) / 3600
            }
            guard point.soc < prev.soc else { continue }
            if let first = start {
                let drop = first.soc - point.soc
                guard drop >= 5 else { continue }
                let hours = (point.t - first.t) / 3600
                if hours >= 5.0 / 60 {
                    windows.append(Window(run: run, power: energy / hours, rate: drop / hours))
                }
            }
            start = point
            energy = 0
        }

        let runs = Set(windows.map(\.run))
        report.windowCount = windows.count
        report.runCount = runs.count
        report.minimumPower = windows.map(\.power).min()
        report.maximumPower = windows.map(\.power).max()
        guard windows.count >= 12 else {
            report.outcome = .insufficientWindows
            return report
        }
        guard runs.count >= 3 else {
            report.outcome = .insufficientRuns
            return report
        }
        guard let model = regression(windows, minimumSpan: 30) else {
            report.outcome = .insufficientLoadSpan
            return report
        }
        report.candidate = model
        guard model.plausible(capacity: capacity) else {
            report.outcome = .implausibleCoefficients
            return report
        }

        // Require improvement on independent discharge runs, not merely a
        // better fit to the training data. Reject unstable or sparse fits.
        var baselineError = 0.0
        var calibratedError = 0.0
        for run in runs.sorted() {
            let training = windows.filter { $0.run != run }
            guard let heldOutModel = regression(training, minimumSpan: 15) else {
                report.outcome = .unstableHeldOutFit
                report.rejectedRun = run
                return report
            }
            guard heldOutModel.plausible(capacity: capacity) else {
                report.outcome = .implausibleHeldOutFit
                report.rejectedRun = run
                report.rejectedFold = heldOutModel
                return report
            }
            for window in windows where window.run == run {
                baselineError += abs(window.power / capacity * 100 - window.rate) / window.rate
                calibratedError += abs(heldOutModel.rate(at: window.power) - window.rate) / window.rate
            }
        }
        report.baselineError = baselineError / Double(windows.count)
        report.calibratedError = calibratedError / Double(windows.count)
        report.outcome = calibratedError < baselineError ? .accepted : .noImprovement
        return report
    }

    private static func regression(_ windows: [Window], minimumSpan: Double) -> Self? {
        guard windows.count >= 3,
              let minPower = windows.map(\.power).min(),
              let maxPower = windows.map(\.power).max(),
              maxPower - minPower >= minimumSpan else { return nil }
        let n = Double(windows.count)
        let x = windows.reduce(0) { $0 + $1.power } / n
        let y = windows.reduce(0) { $0 + $1.rate } / n
        let variance = windows.reduce(0) { $0 + pow($1.power - x, 2) }
        guard variance > 0 else { return nil }
        let covariance = windows.reduce(0) { $0 + ($1.power - x) * ($1.rate - y) }
        let slope = covariance / variance
        return Self(intercept: y - slope * x, slope: slope)
    }

    private func plausible(capacity: Double) -> Bool {
        // Broad bounds on effective (not physical) coefficients, relative to
        // nameplate capacity. Prevent unstable extrapolation from noisy SoC.
        let idleWatts = intercept * capacity / 100
        let relativeSlope = slope * capacity / 100
        return idleWatts.isFinite && (0...50).contains(idleWatts)
            && relativeSlope.isFinite && (0.5...2.0).contains(relativeSlope)
    }

    public func rate(at power: Double) -> Double {
        intercept + slope * power
    }
}
