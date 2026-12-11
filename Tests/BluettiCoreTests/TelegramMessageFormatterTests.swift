import Foundation
import XCTest
@testable import BluettiCore

final class TelegramMessageFormatterTests: XCTestCase {
    func testOfflineStatus() {
        var reading = Reading(model: "AC70P", soc: 68, acIn: 0, dcIn: 0, acOut: 93, dcOut: 0)
        reading.acInputVoltage = 0
        let text = TelegramMessageFormatter.status(reading: reading, stale: false)
        XCTAssertTrue(text.contains("🔋 <b>AC70P · Status · Test</b>"))
        XCTAssertTrue(text.contains("AC input: <b>0.0 V</b>"))
        XCTAssertTrue(text.contains("Battery: <b>68%</b>"))
        XCTAssertTrue(text.contains("Load: <b>93 W</b>"))
        XCTAssertTrue(text.contains("Time left: <b>≈ 6 h 19 min</b>"))
    }

    func testRequestedStatus() {
        var reading = Reading(model: "AC70P", soc: 68, acIn: 0, dcIn: 0, acOut: 93, dcOut: 0)
        reading.acInputVoltage = 0
        reading.chargingModeRaw = ChargingMode.turbo.rawValue
        let text = TelegramMessageFormatter.status(reading: reading, stale: false, test: false, adaptive: true)
        XCTAssertFalse(text.contains("Test"))
        XCTAssertTrue(text.contains("Updated ·"))
        XCTAssertTrue(text.contains("Charging mode: <b>Adaptive · Turbo</b>"))
        XCTAssertTrue(text.contains("Time left:"))
        XCTAssertTrue(text.contains("AC input: <b>Offline</b> · <b>0.0 V</b>"))
        let stale = TelegramMessageFormatter.status(reading: reading, stale: true, test: false, adaptive: true)
        XCTAssertTrue(stale.contains("Last known data"))
        XCTAssertTrue(stale.contains("Last reading"))
        XCTAssertTrue(stale.contains("68%"))
        XCTAssertFalse(stale.contains("Adaptive"))
        XCTAssertTrue(TelegramMessageFormatter.status(reading: nil, stale: true, test: false)
            .contains("Station data unavailable"))
    }

    func testStatusIconPriorityAndConfiguredThresholds() {
        var reading = Reading(model: "AC70P", soc: 50)
        reading.acInputVoltage = 0
        func status(stale: Bool = false) -> String {
            TelegramMessageFormatter.status(reading: reading, stale: stale, test: false,
                                             warningPercent: 25, criticalPercent: 8)
        }
        XCTAssertTrue(status().hasPrefix("🔋"))
        reading.soc = 26
        XCTAssertTrue(status().hasPrefix("🔋"))
        reading.soc = 25
        XCTAssertTrue(status().hasPrefix("🪫"))
        reading.soc = 9
        XCTAssertTrue(status().hasPrefix("🪫"))
        reading.soc = 8
        XCTAssertTrue(status().hasPrefix("🚨"))
        reading.acInputVoltage = 230
        XCTAssertTrue(status().hasPrefix("⚡"))
        XCTAssertTrue(status(stale: true).hasPrefix("⚠️"))
        reading.soc = 100
        XCTAssertTrue(status().hasPrefix("⚡"))
        reading.acInputVoltage = nil
        XCTAssertTrue(status().hasPrefix("⚠️"))
        reading.acInputVoltage = .nan
        XCTAssertTrue(status().hasPrefix("⚠️"))
        XCTAssertTrue(TelegramMessageFormatter.status(reading: nil, stale: true, test: false).hasPrefix("⚠️"))
    }

    func testOutageFormatsAreIndependentAndCompact() {
        var reading = Reading(model: "AC70P", soc: 100, acIn: 0, dcIn: 0, acOut: 54, dcOut: 0)
        reading.acInputVoltage = 0
        let event = GridEvent(presence: .offline, observedAt: Date(timeIntervalSince1970: 0), observedOutageDuration: nil)
        XCTAssertEqual(TelegramMessageFormatter.event(event, reading: reading),
                       "🔌 <b>AC70P · Input Lost</b>\n\nBattery: <b>100%</b>\nLoad: <b>54 W</b>\nTime left: <b>≈ 16 h</b>")
        let native = NativeMessageFormatter.event(event, reading: reading)
        XCTAssertEqual(native.title, "AC70P · Input Lost")
        XCTAssertEqual(native.body, "Battery 100% · Load 54 W\n≈ 16 h left")
        XCTAssertFalse(native.critical)
    }

    func testStaleReadingDoesNotAdvertiseLiveValues() {
        let reading = Reading(model: "A<&>B", soc: 68)
        let text = TelegramMessageFormatter.status(reading: reading, stale: true)
        XCTAssertTrue(text.contains("A&lt;&amp;&gt;B"))
        XCTAssertTrue(text.contains("Live data unavailable"))
        XCTAssertFalse(text.contains("68%"))
        XCTAssertEqual(NativeMessageFormatter.status(reading: reading, stale: true).body, "Live data unavailable")
        XCTAssertEqual(NativeMessageFormatter.status(reading: nil, stale: true).body, "Station data unavailable")
    }

    func testRestorationDuration() {
        var reading = Reading(model: "AC70P", soc: 50, acIn: 300, dcIn: 0, acOut: 100, dcOut: 0)
        reading.acInputVoltage = 234.5
        let event = GridEvent(presence: .online, observedAt: Date(timeIntervalSince1970: 0), observedOutageDuration: 7500)
        let text = TelegramMessageFormatter.event(event, reading: reading)
        XCTAssertTrue(text.contains("⚡ <b>AC70P · Input Restored</b>"))
        XCTAssertTrue(text.contains("Outage: <b>2 h 5 min</b>"))
        XCTAssertTrue(text.contains("Voltage: <b>234.5 V</b>"))
        XCTAssertTrue(text.contains("To full: <b>≈"))
        XCTAssertFalse(text.contains("Observed"))
        let native = NativeMessageFormatter.event(event, reading: reading)
        XCTAssertEqual(native.title, "AC70P · Input Restored")
        XCTAssertTrue(native.body.hasPrefix("234.5 V · Outage 2 h 5 min\nBattery 50%"))
        XCTAssertEqual(native.body.components(separatedBy: "\n").count, 2)
    }

    func testOutageDurationUncertainty() {
        let reading = Reading(model: "AC70P", soc: 50)
        let estimated = GridEvent(presence: .online, observedAt: Date(timeIntervalSince1970: 7500),
                                  observedOutageDuration: 7500, outageDurationEstimated: true)
        let unknown = GridEvent(presence: .online, observedAt: Date(timeIntervalSince1970: 7500),
                                observedOutageDuration: nil)
        XCTAssertTrue(TelegramMessageFormatter.event(estimated, reading: reading)
            .contains("Outage: <b>≈ 2 h 5 min</b> (monitoring gaps)"))
        XCTAssertTrue(TelegramMessageFormatter.event(unknown, reading: reading)
            .contains("Outage: <b>Unknown</b> (start not observed)"))
        XCTAssertTrue(NativeMessageFormatter.event(estimated, reading: reading).body.contains("Outage ≈ 2 h 5 min"))
        XCTAssertTrue(NativeMessageFormatter.event(unknown, reading: reading).body.contains("Outage unknown"))
    }

    func testDelayedDeliveryPreservesOriginalTime() {
        let date = Date(timeIntervalSince1970: 1000)
        let text = "Original"
        XCTAssertEqual(TelegramMessageFormatter.forDelivery(text, observedAt: nil, now: date), text)
        XCTAssertEqual(TelegramMessageFormatter.forDelivery(text, observedAt: date, now: date.addingTimeInterval(59)), text)
        let delayed = TelegramMessageFormatter.forDelivery(text, observedAt: date, now: date.addingTimeInterval(60))
        XCTAssertTrue(delayed.hasPrefix("Original\n\nObserved: "))
    }

    func testBatterySeverityAndFullyCharged() {
        let reading = Reading(model: "AC70P", soc: 10, acIn: 0, dcIn: 0, acOut: 108, dcOut: 0)
        let warning = NativeMessageFormatter.battery(.warning, reading: reading)
        let critical = NativeMessageFormatter.battery(.critical, reading: reading)
        XCTAssertEqual(warning.title, "🪫 AC70P · Low Battery")
        XCTAssertEqual(critical.title, "🚨 AC70P · Critical Battery")
        XCTAssertFalse(warning.critical)
        XCTAssertTrue(critical.critical)
        XCTAssertEqual(critical.body, "10% remaining · ≈ 48 min left\nLoad 108 W")
        let full = Reading(model: "AC70P", soc: 100, acIn: 100, dcIn: 0, acOut: 180, dcOut: 0)
        XCTAssertEqual(NativeMessageFormatter.battery(.full, reading: full).body, "Battery 100%")
        XCTAssertEqual(TelegramMessageFormatter.battery(.full, reading: full), "🔋 <b>AC70P · Fully Charged</b>\n\nBattery: <b>100%</b>")
    }
}
