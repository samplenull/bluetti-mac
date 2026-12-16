import Foundation
import XCTest
@testable import BluettiCore

final class StationETAComparisonTests: XCTestCase {
    private func reading() -> Reading {
        var value = Reading(model: "AC70P", soc: 25, acIn: 0, dcIn: 0,
                            acOut: 97, dcOut: 0)
        value.acInputVoltage = 0
        value.stationETARaw = 20
        return value
    }

    func testStationRuntimeDoesNotReplaceAppEstimate() throws {
        var value = reading()
        let baseline = value.eta
        let observation = try XCTUnwrap(value.stationDischargeETA)
        XCTAssertEqual(observation.stationMinutes, 120)
        XCTAssertEqual(observation.calculatedMinutes, 134)
        XCTAssertEqual(observation.calibrated, false)
        XCTAssertEqual(observation.differenceMinutes, 14)
        XCTAssertEqual(try XCTUnwrap(observation.relativeDifference), 14.0 / 120, accuracy: 0.0001)
        value.stationETARaw = nil
        XCTAssertNil(value.stationDischargeETA)
        XCTAssertEqual(value.eta, baseline)
    }

    func testRuntimeRequiresVerifiedDischargeContext() {
        var value = reading()
        value.acInputVoltage = nil
        XCTAssertNil(value.stationDischargeETA)
        value = reading()
        value.acInputVoltage = 230
        XCTAssertNil(value.stationDischargeETA)
        value = reading()
        value.dcIn = 5
        XCTAssertNil(value.stationDischargeETA)
        value = reading()
        value.dcIn = nil
        XCTAssertNil(value.stationDischargeETA)
        value = reading()
        value.acOut = 0
        XCTAssertNil(value.stationDischargeETA)
        value = reading()
        value.model = "AC70"
        XCTAssertNil(value.stationDischargeETA)
        value = reading()
        value.stationETARaw = UInt16.max
        XCTAssertNil(value.stationDischargeETA)
    }

    func testZeroStationRuntimeHasNoRelativeDifference() throws {
        var value = reading()
        value.stationETARaw = 0
        let observation = try XCTUnwrap(value.stationDischargeETA)
        XCTAssertEqual(observation.stationMinutes, 0)
        XCTAssertNil(observation.relativeDifference)
        XCTAssertEqual(observation.differenceMinutes, observation.calculatedMinutes)
        value.soc = 0
        XCTAssertNil(value.stationDischargeETA?.calculatedMinutes)
        XCTAssertEqual(value.stationDischargeETA?.stationMinutes, 0)
    }

    func testHistoryKeepsPairedLastSampleAndDecodesLegacyData() throws {
        let observation = DischargeETAObservation(stationMinutes: 120, calculatedMinutes: 107, calibrated: true)
        var history = History()
        XCTAssertTrue(history.add(t: 61, input: 0, output: 97, soc: 25))
        history.attachDischargeETA(observation, at: 61)
        XCTAssertEqual(history.raw.last?.dischargeETA, observation)
        XCTAssertTrue(history.add(t: 64, input: 0, output: 97, soc: 25))
        history.attachDischargeETA(observation, at: 61)
        XCTAssertNil(history.raw.last?.dischargeETA)
        let current = DischargeETAObservation(stationMinutes: 114, calculatedMinutes: 105, calibrated: true)
        history.attachDischargeETA(current, at: 64)
        XCTAssertTrue(history.add(t: 121, input: 0, output: 97, soc: 24))
        XCTAssertEqual(history.minutes.last?.t, 64)
        XCTAssertEqual(history.minutes.last?.dischargeETA, current)
        let encoded = try JSONEncoder().encode(history)
        let decoded = try JSONDecoder().decode(History.self, from: encoded)
        XCTAssertEqual(decoded.raw, history.raw)
        XCTAssertEqual(decoded.minutes, history.minutes)
        // Remove the new optional fields to emulate a pre-upgrade history file,
        // including its in-progress minute bucket.
        func removeETA(_ object: Any) -> Any {
            if let dict = object as? [String: Any] {
                return dict.filter { $0.key != "dischargeETA" }.mapValues(removeETA)
            }
            if let array = object as? [Any] { return array.map(removeETA) }
            return object
        }
        let legacy = try JSONSerialization.data(withJSONObject: removeETA(JSONSerialization.jsonObject(with: encoded)))
        let restored = try JSONDecoder().decode(History.self, from: legacy)
        XCTAssertEqual(restored.raw.count, history.raw.count)
        XCTAssertTrue(restored.raw.allSatisfy { $0.dischargeETA == nil })
        XCTAssertNil(restored.minutes.last?.dischargeETA)
    }
}
