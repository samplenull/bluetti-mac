import Foundation

public enum GridPresence: String, Codable, Equatable, Sendable {
    case online, offline
}

public struct GridEvent: Equatable, Sendable {
    public let presence: GridPresence
    /// First observation in the confirmed run, not an asserted utility event time.
    public let observedAt: Date
    public let observedOutageDuration: TimeInterval?
    /// The observation window includes a gap or an uncertain start.
    public let outageDurationEstimated: Bool

    public init(presence: GridPresence, observedAt: Date, observedOutageDuration: TimeInterval?,
                outageDurationEstimated: Bool = false) {
        self.presence = presence
        self.observedAt = observedAt
        self.observedOutageDuration = observedOutageDuration
        self.outageDurationEstimated = outageDurationEstimated
    }
}

public struct GridEventDetector: Sendable {
    public struct Snapshot: Codable, Equatable, Sendable {
        public var confirmed: GridPresence?
        public var outageStartedAt: Date?
        // Optional for compatibility with previously persisted snapshots.
        public var outageInterrupted: Bool?
        public init(confirmed: GridPresence? = nil, outageStartedAt: Date? = nil,
                    outageInterrupted: Bool? = nil) {
            self.confirmed = confirmed
            self.outageStartedAt = outageStartedAt
            self.outageInterrupted = outageInterrupted
        }
    }

    public private(set) var snapshot: Snapshot
    private var candidate: GridPresence?
    private var candidateSince: Date?
    private var candidateCount = 0
    private var lastValidAt: Date?
    private var continuous = false

    public init(snapshot: Snapshot = Snapshot()) {
        self.snapshot = snapshot
        // Preserve an observed start across restarts, but mark its duration
        // approximate: a restoration could have happened while unobserved.
        if snapshot.confirmed == .offline, snapshot.outageStartedAt != nil {
            self.snapshot.outageInterrupted = true
        }
    }

    public mutating func interrupt() {
        clearCandidate()
        lastValidAt = nil
        continuous = false
        if snapshot.confirmed == .offline, snapshot.outageStartedAt != nil {
            snapshot.outageInterrupted = true
        }
    }

    private mutating func clearCandidate() {
        candidate = nil
        candidateSince = nil
        candidateCount = 0
    }

    /// Input voltage is normalized at the device boundary. Missing or invalid
    /// samples interrupt a run but never become a power-loss event.
    public mutating func observe(voltage: Double?, at: Date,
                                 confirmation: TimeInterval, maxGap: TimeInterval) -> GridEvent? {
        guard let voltage, voltage.isFinite, voltage >= 0 else {
            interrupt()
            return nil
        }
        if let lastValidAt {
            let elapsed = at.timeIntervalSince(lastValidAt)
            guard elapsed > 0 else { return nil }
            if elapsed > maxGap { interrupt() }
        }
        lastValidAt = at
        let next: GridPresence = voltage == 0 ? .offline : .online
        if next == snapshot.confirmed {
            clearCandidate()
            continuous = true
            return nil
        }
        if next != candidate {
            candidate = next
            candidateSince = at
            candidateCount = 1
            return nil
        }
        candidateCount += 1
        guard candidateCount >= 2, let since = candidateSince,
              at.timeIntervalSince(since) >= confirmation else { return nil }

        let previous = snapshot.confirmed
        let duration = next == .online ? snapshot.outageStartedAt.map {
            max(0, since.timeIntervalSince($0))
        } : nil
        let estimated = duration != nil && snapshot.outageInterrupted == true
        snapshot.confirmed = next
        if next == .offline, previous == .online {
            snapshot.outageStartedAt = since
            snapshot.outageInterrupted = !continuous
        } else {
            snapshot.outageStartedAt = nil
            snapshot.outageInterrupted = nil
        }
        clearCandidate()
        continuous = true
        // Establish initial baseline silently.
        guard previous != nil else { return nil }
        return GridEvent(presence: next, observedAt: since, observedOutageDuration: duration,
                         outageDurationEstimated: estimated)
    }
}
