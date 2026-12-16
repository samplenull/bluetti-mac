import XCTest
@testable import BluettiCore

final class LowLoadEtaTests: XCTestCase {
    private func reading(soc: Double = 5, load: Double, input: Double = 0,
                         voltage: Double? = 0, dcInput: Double = 0) -> Reading {
        var value = Reading(model: "AC70P", soc: soc, acIn: input, dcIn: dcInput,
                            acOut: load, dcOut: 0)
        value.acInputVoltage = voltage
        return value
    }

    func testLowLoadDuringConfirmedOutage() {
        XCTAssertEqual(reading(load: 20).eta, .toEmpty(minutes: 130))
        XCTAssertEqual(reading(load: 25).eta, .toEmpty(minutes: 104))
        XCTAssertEqual(reading(load: 30).eta, .toEmpty(minutes: 86))
        XCTAssertEqual(reading(soc: 1, load: 20).eta, .toEmpty(minutes: 26))
    }

    func testSmallNetDifferencesWithInputOrUnknownVoltageRemainFiltered() {
        XCTAssertNil(reading(load: 25, voltage: 230).eta)
        XCTAssertNil(reading(load: 25, voltage: nil).eta)
        XCTAssertNil(reading(load: 25, dcInput: 5).eta)
        XCTAssertNil(reading(load: 40, input: 20, voltage: 230).eta)
    }

    func testZeroLoadEmptyBatteryAndExcessiveEtaRemainFiltered() {
        XCTAssertNil(reading(load: 0).eta)
        XCTAssertNil(reading(soc: 0, load: 20).eta)
        XCTAssertNil(reading(soc: 100, load: 1).eta)
    }

    func testExistingHighLoadAndChargingEstimatesRemainAvailable() {
        XCTAssertEqual(reading(load: 100, voltage: nil).eta, .toEmpty(minutes: 26))
        XCTAssertEqual(reading(soc: 50, load: 0, input: 100, voltage: 230).eta,
                       .toFull(minutes: 259))
    }
}
