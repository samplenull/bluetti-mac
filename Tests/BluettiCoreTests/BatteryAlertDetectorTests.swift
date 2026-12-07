import XCTest
@testable import BluettiCore

final class BatteryAlertDetectorTests: XCTestCase {
    func testWarningAndCriticalOnlyWhileDischarging() {
        var detector = BatteryAlertDetector()
        func observe(_ soc: Double?, _ activity: MenuBatteryActivity = .discharging) -> BatteryAlertLevel? {
            detector.observe(soc: soc, activity: activity, warning: 30, critical: 10)
        }
        XCTAssertNil(observe(30, .charging))
        XCTAssertNil(observe(10, .idle))
        XCTAssertEqual(observe(30), .warning)
        XCTAssertNil(observe(29))
        XCTAssertEqual(observe(10), .critical)
        XCTAssertNil(observe(9))
        XCTAssertNil(observe(nil))
    }

    func testCriticalFirstAndPersistence() throws {
        var detector = BatteryAlertDetector()
        XCTAssertEqual(detector.observe(soc: 8, activity: .discharging, warning: 30, critical: 10), .critical)
        let data = try JSONEncoder().encode(detector.snapshot)
        detector = BatteryAlertDetector(snapshot: try JSONDecoder().decode(BatteryAlertDetector.Snapshot.self, from: data))
        XCTAssertNil(detector.observe(soc: 8, activity: .discharging, warning: 30, critical: 10))
    }

    func testRearmAfterRecovery() {
        var detector = BatteryAlertDetector()
        func observe(_ soc: Double, _ activity: MenuBatteryActivity = .discharging) -> BatteryAlertLevel? {
            detector.observe(soc: soc, activity: activity, warning: 30, critical: 10)
        }
        XCTAssertEqual(observe(30), .warning)
        XCTAssertNil(observe(34, .charging))
        XCTAssertNil(observe(30))
        XCTAssertEqual(observe(10), .critical)
        XCTAssertNil(observe(14, .charging))
        XCTAssertNil(observe(10))
        XCTAssertNil(observe(15, .charging))
        XCTAssertEqual(observe(10), .critical)
        XCTAssertNil(observe(35, .charging))
        XCTAssertEqual(observe(30), .warning)
    }

    func testIndependentLevelsAndInvalidSamples() {
        var detector = BatteryAlertDetector()
        XCTAssertEqual(detector.observe(soc: 8, activity: .discharging, warning: 30, critical: 10, criticalEnabled: false), .warning)
        XCTAssertEqual(detector.observe(soc: 8, activity: .discharging, warning: 30, critical: 10, warningEnabled: false), .critical)
        XCTAssertNil(detector.observe(soc: .nan, activity: .discharging, warning: 30, critical: 10))
        XCTAssertNil(detector.observe(soc: 20, activity: .discharging, warning: 10, critical: 30))
    }

    func testFullChargeTransitionAndRearm() throws {
        var detector = BatteryAlertDetector()
        func observe(_ soc: Double, _ activity: MenuBatteryActivity = .idle) -> BatteryAlertLevel? {
            detector.observe(soc: soc, activity: activity, warning: 30, critical: 10, fullEnabled: true)
        }
        XCTAssertNil(observe(100))
        XCTAssertNil(observe(99, .charging))
        XCTAssertNil(observe(100))
        XCTAssertNil(observe(95, .discharging))
        XCTAssertNil(observe(99, .charging))
        XCTAssertEqual(observe(100), .full)
        XCTAssertNil(observe(100))
        let data = try JSONEncoder().encode(detector.snapshot)
        detector = BatteryAlertDetector(snapshot: try JSONDecoder().decode(BatteryAlertDetector.Snapshot.self, from: data))
        XCTAssertNil(observe(100))
        XCTAssertNil(observe(94, .discharging))
        XCTAssertEqual(observe(100), .full)
    }

    func testFullChargeWhileExternalDCLoadLooksLikeDischarge() {
        var detector = BatteryAlertDetector()
        let charging = Reading(model: "AC70P", soc: 99, acIn: 200, dcIn: 0, acOut: 80, dcOut: 60)
        let first = MenuBatteryActivity.next(previous: .idle, reading: charging)
        XCTAssertEqual(first, .charging)
        XCTAssertNil(detector.observe(soc: charging.soc, activity: first,
                                      warning: 30, critical: 10, fullEnabled: true))

        // Independent power readings can indicate negative net power at 100%.
        let full = Reading(model: "AC70P", soc: 100, acIn: 80, dcIn: 0, acOut: 80, dcOut: 60)
        let activity = MenuBatteryActivity.next(previous: first, reading: full)
        XCTAssertEqual(activity, .discharging)
        XCTAssertEqual(detector.observe(soc: full.soc, activity: activity,
                                        warning: 30, critical: 10, fullEnabled: true), .full)
        XCTAssertNil(detector.observe(soc: full.soc, activity: .idle,
                                      warning: 30, critical: 10, fullEnabled: true))
    }

    func testFirstObservedPartialChargeAndIndependentChannels() {
        var telegram = BatteryAlertDetector()
        var local = BatteryAlertDetector()
        XCTAssertNil(telegram.observe(soc: 98, activity: .charging, warning: 30, critical: 10, fullEnabled: true))
        XCTAssertEqual(telegram.observe(soc: 100, activity: .idle, warning: 30, critical: 10, fullEnabled: true), .full)
        XCTAssertEqual(telegram.observe(soc: 8, activity: .discharging, warning: 30, critical: 10, warningEnabled: false), .critical)
        XCTAssertEqual(local.observe(soc: 8, activity: .discharging, warning: 30, critical: 10, criticalEnabled: false), .warning)
        XCTAssertNil(local.observe(soc: 100, activity: .idle, warning: 30, critical: 10, fullEnabled: false))
    }

    func testMessageFormatting() {
        let reading = Reading(model: "AC70P", soc: 9, acIn: 0, dcIn: 0, acOut: 100, dcOut: 0)
        let html = TelegramMessageFormatter.battery(.critical, reading: reading)
        XCTAssertTrue(html.contains("Critical battery"))
        XCTAssertTrue(html.contains("9%"))
        XCTAssertTrue(html.contains("Discharging"))
        let plain = TelegramMessageFormatter.nativeBody(html)
        XCTAssertFalse(plain.contains("<b>"))
        XCTAssertTrue(plain.contains("9%"))
        let full = TelegramMessageFormatter.battery(.full, reading: Reading(model: "AC70P", soc: 100))
        XCTAssertTrue(full.contains("Battery fully charged"))
        XCTAssertTrue(full.contains("100%"))
        XCTAssertFalse(full.contains("Discharging"))
    }
}
