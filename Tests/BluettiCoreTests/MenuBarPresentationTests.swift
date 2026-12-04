import XCTest
@testable import BluettiCore

final class MenuBarPresentationTests: XCTestCase {
    private func present(_ r: Reading?, activity: MenuBatteryActivity = .idle,
                         voltage: MenuVoltageStyle = .always, connected: Bool = true) -> MenuBarPresentation {
        MenuBarPresentation(reading: r, connected: connected, activity: activity,
                            showPower: true, showPercent: true, powerStyle: .adaptive,
                            batteryIcon: .active, voltageStyle: voltage,
                            lowVoltage: 207, highVoltage: 253, showETA: false)
    }

    func testBypassAndDischarge() {
        var r = Reading(model: "AC70P", soc: 100, acIn: 93, dcIn: 0, acOut: 93, dcOut: 0)
        r.acInputVoltage = 240
        XCTAssertEqual(present(r).text, "100% · 93 W · 240 V")
        XCTAssertNil(present(r).symbol)
        XCTAssertEqual(present(r, voltage: .abnormal).text, "100% · 93 W")
        r.acIn = 0
        r.acInputVoltage = 0
        let activity = MenuBatteryActivity.next(previous: .idle, reading: r)
        XCTAssertEqual(activity, .discharging)
        XCTAssertEqual(present(r, activity: activity).text, "100% · −93 W · 0 V")
        XCTAssertNotNil(present(r, activity: activity).symbol)
        XCTAssertEqual(present(r, connected: false).text, "—")
    }

    func testHysteresisAndUnknownVoltage() {
        var r = Reading(model: "AC70P", soc: 50, acIn: 125, acOut: 100)
        XCTAssertEqual(MenuBatteryActivity.next(previous: .idle, reading: r), .idle)
        XCTAssertEqual(MenuBatteryActivity.next(previous: .charging, reading: r), .charging)
        XCTAssertEqual(present(r).text, "50% · 100 W")
        r.acInputVoltage = 190
        XCTAssertEqual(present(r, voltage: .abnormal).text, "50% · 100 W · 190 V")
    }
}
