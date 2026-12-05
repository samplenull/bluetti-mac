import Foundation
import XCTest
@testable import BluettiCore

final class TelegramMessageFormatterTests: XCTestCase {
    func testOfflineStatus() {
        var reading = Reading(model: "AC70P", soc: 68, acIn: 0, dcIn: 0, acOut: 93, dcOut: 0)
        reading.acInputVoltage = 0
        let text = TelegramMessageFormatter.status(reading: reading, stale: false)
        XCTAssertTrue(text.contains("🔴 AC input: <b>Offline</b> · 0.0 V"))
        XCTAssertTrue(text.contains("Battery: <b>68%</b>"))
        XCTAssertTrue(text.contains("Output: <b>93 W</b>"))
        XCTAssertTrue(text.contains("Time left: <b>≈ 6 h 19 min</b>"))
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
        XCTAssertTrue(text.contains("🟢 <b>AC input restored</b>"))
        XCTAssertTrue(text.contains("Outage: <b>2 h 5 min</b>"))
        XCTAssertTrue(text.contains("234.5 V"))
        XCTAssertTrue(text.contains("To full: <b>≈"))
    }
}
