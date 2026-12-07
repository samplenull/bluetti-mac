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

    func testMessageFormatting() {
        let reading = Reading(model: "AC70P", soc: 9, acIn: 0, dcIn: 0, acOut: 100, dcOut: 0)
        let html = TelegramMessageFormatter.battery(.critical, reading: reading)
        XCTAssertTrue(html.contains("Critical battery"))
        XCTAssertTrue(html.contains("9%"))
        XCTAssertTrue(html.contains("Discharging"))
        let plain = TelegramMessageFormatter.nativeBody(html)
        XCTAssertFalse(plain.contains("<b>"))
        XCTAssertTrue(plain.contains("9%"))
    }
}
