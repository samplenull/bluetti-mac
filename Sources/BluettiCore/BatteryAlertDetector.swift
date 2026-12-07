import Foundation

public enum BatteryAlertLevel: String, Codable, Equatable, Sendable {
    case warning, critical, full

    public var title: String {
        switch self {
        case .warning: return "Low battery"
        case .critical: return "Critical battery"
        case .full: return "Battery fully charged"
        }
    }
}

/// Latches are persisted per station so reconnecting or restarting does not
/// repeat an alert. Recovery above each threshold by 5 points rearms it.
public struct BatteryAlertDetector: Sendable {
    public struct Snapshot: Codable, Equatable, Sendable {
        public var warned = false
        public var critical = false
        // Optional for migration. nil means no observed baseline yet.
        public var fullArmed: Bool? = nil
        public init() {}
    }

    public private(set) var snapshot: Snapshot
    public init(snapshot: Snapshot = Snapshot()) { self.snapshot = snapshot }

    public mutating func observe(soc: Double?, activity: MenuBatteryActivity,
                                 warning: Int, critical: Int,
                                 warningEnabled: Bool = true, criticalEnabled: Bool = true,
                                 fullEnabled: Bool = false) -> BatteryAlertLevel? {
        guard (5...95).contains(warning), (1...90).contains(critical),
              critical < warning, let soc, soc.isFinite, (0...100).contains(soc) else { return nil }
        if soc >= Double(warning + 5) { snapshot.warned = false }
        if soc >= Double(critical + 5) { snapshot.critical = false }
        // A first reading at 100% is a silent baseline, not a new charge event.
        // After a full charge, rearm only after reaching 95% or below.
        if soc == 100 {
            let armed = snapshot.fullArmed == true
            snapshot.fullArmed = false
            // SOC is authoritative for reaching full charge. External loads
            // and estimated net battery activity must not suppress this event.
            if armed, fullEnabled { return .full }
        } else if snapshot.fullArmed == nil || soc <= 95 {
            snapshot.fullArmed = true
        }
        guard activity == .discharging else { return nil }
        if criticalEnabled, soc <= Double(critical), !snapshot.critical {
            snapshot.critical = true
            snapshot.warned = true
            return .critical
        }
        if warningEnabled, soc <= Double(warning), !snapshot.warned {
            snapshot.warned = true
            return .warning
        }
        return nil
    }
}
