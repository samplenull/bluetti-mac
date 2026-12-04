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
    func testInputFirstAndVoltageWarning() {
        var r = Reading(model: "AC70P", soc: 100, acIn: 530, dcIn: 0, acOut: 93, dcOut: 0)
        r.acInputVoltage = 189
        func label(_ r: Reading, connected: Bool = true) -> MenuBarPresentation {
            MenuBarPresentation(reading: r, connected: connected, activity: .idle,
                                showPower: true, showPercent: true, powerStyle: .priority,
                                batteryIcon: .never, voltageStyle: .warning, lowVoltage: 207,
                                highVoltage: 253, showETA: false)
        }
        XCTAssertEqual(label(r).percent, "100%")
        XCTAssertEqual(label(r).power, "530 W")
        XCTAssertEqual(label(r).direction, .input)
        XCTAssertTrue(label(r).voltageWarning)
        XCTAssertNil(label(r).extra)
        XCTAssertFalse(label(r, connected: false).voltageWarning)
        r.acIn = 0
        r.acInputVoltage = 0
        XCTAssertEqual(label(r).power, "93 W")
        XCTAssertEqual(label(r).direction, .output)
        XCTAssertFalse(label(r).voltageWarning)
        r.acInputVoltage = nil
        XCTAssertFalse(label(r).voltageWarning)
        r.acInputVoltage = 254
        XCTAssertTrue(label(r).voltageWarning)
        r.acInputVoltage = 240
        XCTAssertFalse(label(r).voltageWarning)
    }
}
