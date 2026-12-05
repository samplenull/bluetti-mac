import Foundation

public enum GridPresence: String, Codable, Equatable, Sendable {
    case online, offline
}

public struct GridEvent: Equatable, Sendable {
    public let presence: GridPresence
    /// First observation in the confirmed run, not an asserted utility event time.
    public let observedAt: Date
    public let observedOutageDuration: TimeInterval?
}

public struct GridEventDetector: Sendable {
    public struct Snapshot: Codable, Equatable, Sendable {
        public var confirmed: GridPresence?
        public var outageStartedAt: Date?
        public init(confirmed: GridPresence? = nil, outageStartedAt: Date? = nil) {
            self.confirmed = confirmed
            self.outageStartedAt = outageStartedAt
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
        // We cannot claim continuous observation across process restarts.
        self.snapshot.outageStartedAt = nil
    }

    public mutating func interrupt() {
        clearCandidate()
        lastValidAt = nil
        continuous = false
        snapshot.outageStartedAt = nil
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
        snapshot.confirmed = next
        snapshot.outageStartedAt = next == .offline && previous == .online && continuous ? since : nil
        clearCandidate()
        continuous = true
        // Establish initial baseline silently.
        guard previous != nil else { return nil }
        return GridEvent(presence: next, observedAt: since, observedOutageDuration: duration)
    }
}
