import Foundation
import XCTest
@testable import BluettiCore

final class TelegramMessageFormatterTests: XCTestCase {
    func testOfflineStatus() {
        var reading = Reading(model: "AC70P", soc: 68, acIn: 0, dcIn: 0, acOut: 93, dcOut: 0)
        reading.acInputVoltage = 0
        let text = TelegramMessageFormatter.status(reading: reading, stale: false)
        XCTAssertTrue(text.contains("🔌 AC input: <b>Offline</b> · 0.0 V"))
        XCTAssertTrue(text.contains("Battery: <b>68%</b>"))
        XCTAssertTrue(text.contains("Output: <b>93 W</b>"))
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
        let stale = TelegramMessageFormatter.status(reading: reading, stale: true, test: false, adaptive: true)
        XCTAssertTrue(stale.contains("Last known data"))
        XCTAssertTrue(stale.contains("Last reading"))
        XCTAssertTrue(stale.contains("68%"))
        XCTAssertFalse(stale.contains("Adaptive"))
        XCTAssertTrue(TelegramMessageFormatter.status(reading: nil, stale: true, test: false)
            .contains("Station data unavailable"))
    }

    func testEventIconsMatchNativeTitles() {
        let reading = Reading(model: "AC70P", soc: 10)
        let loss = GridEvent(presence: .offline, observedAt: Date(timeIntervalSince1970: 0), observedOutageDuration: nil)
        XCTAssertTrue(TelegramMessageFormatter.event(loss, reading: reading).hasPrefix("🔌 <b>AC input lost</b>"))
        XCTAssertEqual(TelegramMessageFormatter.nativeGridTitle(.offline), "🔌 AC input lost")
        XCTAssertEqual(TelegramMessageFormatter.nativeGridTitle(.online), "⚡ AC input restored")
        for (level, icon) in [(BatteryAlertLevel.warning, "🪫"), (.critical, "⚠️"), (.full, "🔋")] {
            XCTAssertTrue(TelegramMessageFormatter.battery(level, reading: reading).hasPrefix("\(icon) <b>\(level.title)</b>"))
            XCTAssertEqual(TelegramMessageFormatter.nativeBatteryTitle(level), "\(icon) \(level.title)")
        }
    }

    func testStaleReadingDoesNotAdvertiseLiveValues() {
        let reading = Reading(model: "A<&>B", soc: 68)
        let text = TelegramMessageFormatter.status(reading: reading, stale: true)
        XCTAssertTrue(text.contains("A&lt;&amp;&gt;B"))
        XCTAssertTrue(text.contains("Live data unavailable"))
        XCTAssertFalse(text.contains("68%"))
    }

    func testRestorationDuration() {
        var reading = Reading(model: "AC70P", soc: 50, acIn: 300, dcIn: 0, acOut: 100, dcOut: 0)
        reading.acInputVoltage = 234.5
        let event = GridEvent(presence: .online, observedAt: Date(timeIntervalSince1970: 0), observedOutageDuration: 7500)
        let text = TelegramMessageFormatter.event(event, reading: reading)
        XCTAssertTrue(text.contains("⚡ <b>AC input restored</b>"))
        XCTAssertTrue(text.contains("Outage: <b>2 h 5 min</b>"))
        XCTAssertTrue(text.contains("234.5 V"))
        XCTAssertTrue(text.contains("To full: <b>≈"))
    }
    func testOutageDurationUncertainty() {
        let reading = Reading(model: "AC70P", soc: 50)
        let estimated = GridEvent(presence: .online, observedAt: Date(timeIntervalSince1970: 7500),
                                  observedOutageDuration: 7500, outageDurationEstimated: true)
        let unknown = GridEvent(presence: .online, observedAt: Date(timeIntervalSince1970: 7500),
                                observedOutageDuration: nil)
        XCTAssertTrue(TelegramMessageFormatter.event(estimated, reading: reading)
            .contains("Outage: <b>≈ 2 h 5 min</b> <i>(monitoring gaps)</i>"))
        XCTAssertTrue(TelegramMessageFormatter.event(unknown, reading: reading)
            .contains("Outage: <b>Unknown</b> <i>(start not observed)</i>"))
    }
}
