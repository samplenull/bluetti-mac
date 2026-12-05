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
        XCTAssertEqual(present(r, activity: activity).stationIcon, StationIconState(soc: 100))
        XCTAssertNil(present(r, activity: activity).symbol)
        XCTAssertEqual(present(r, connected: false).text, "—")
    }

    func testUnsignedETAAndStationIcon() {
        func label(_ r: Reading, activity: MenuBatteryActivity, connected: Bool = true) -> MenuBarPresentation {
            MenuBarPresentation(reading: r, connected: connected, activity: activity,
                                showPower: true, showPercent: true, powerStyle: .priority,
                                batteryIcon: .active, voltageStyle: .never,
                                lowVoltage: 207, highVoltage: 253, showETA: true, marker: .sign)
        }
        let charging = Reading(model: "AC70P", soc: 50, acIn: 216, acOut: 0)
        let discharging = Reading(model: "AC70P", soc: 50, acIn: 0, acOut: 108)
        XCTAssertEqual(label(charging, activity: .charging).extra, "2 h")
        XCTAssertEqual(label(charging, activity: .charging).power, "+216 W")
        XCTAssertEqual(label(discharging, activity: .discharging).extra, "4 h")
        XCTAssertEqual(label(discharging, activity: .discharging).power, "−108 W")
        XCTAssertEqual(label(charging, activity: .charging).stationIcon, StationIconState(soc: 50))
        XCTAssertEqual(label(discharging, activity: .discharging).stationIcon?.bars, 2)
        XCTAssertEqual(label(charging, activity: .charging).stationIcon,
                       label(discharging, activity: .discharging).stationIcon)
        XCTAssertNil(label(discharging, activity: .discharging, connected: false).stationIcon)
        XCTAssertNil(label(discharging, activity: .discharging, connected: false).extra)
        XCTAssertNil(StationIconState(soc: nil).bars)
        XCTAssertEqual(StationIconState(soc: 0).bars, 0)
        XCTAssertEqual(StationIconState(soc: 1).bars, 1)
        XCTAssertEqual(StationIconState(soc: 100).bars, 4)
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
