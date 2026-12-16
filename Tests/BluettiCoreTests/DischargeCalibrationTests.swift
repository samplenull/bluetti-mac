import XCTest
@testable import BluettiCore

final class DischargeCalibrationTests: XCTestCase {
    // Four independent constant-load runs, with rate = 2 + 0.1 * watts.
    // Each run provides four complete five-point SoC windows.
    private func history(loads: [Double] = [20, 40, 80, 100],
                         voltage: Double? = 0, input: Double = 0,
                         gap: Double = 60) -> [HistoryPoint] {
        var points: [HistoryPoint] = []
        var t = 0.0
        for load in loads {
            let stepMinutes = Int((60 / (2 + 0.1 * load)).rounded())
            for minute in 0...(21 * stepMinutes) {
                t += gap
                points.append(HistoryPoint(t: t, input: input, output: load,
                                           soc: Double(95 - minute / stepMinutes),
                                           voltage: VoltageSummary(sample: voltage)))
            }
            t += 180
        }
        return points
    }

    func testLearnedCoefficientsAndLowLoadETA() throws {
        let model = try XCTUnwrap(DischargeCalibration.fit(points: history(), capacity: 864))
        XCTAssertEqual(model.intercept, 2, accuracy: 0.0001)
        XCTAssertEqual(model.slope, 0.1, accuracy: 0.0001)
        var reading = Reading(model: "AC70P", soc: 5, acIn: 0, acOut: 25)
        reading.acInputVoltage = 0
        XCTAssertEqual(reading.eta, .toEmpty(minutes: 104))
        reading.dischargeCalibration = model
        XCTAssertEqual(try XCTUnwrap(reading.calibratedDischargeRate), 4.5, accuracy: 0.0001)
        XCTAssertEqual(reading.eta, .toEmpty(minutes: 67))
        reading.soc = 1
        XCTAssertEqual(reading.eta, .toEmpty(minutes: 13))
    }

    func testInsufficientOrInvalidHistory() {
        XCTAssertNil(DischargeCalibration.fit(points: history(loads: [20, 40]), capacity: 864))
        XCTAssertNil(DischargeCalibration.fit(points: history(loads: [40, 40, 40, 40]), capacity: 864))
        XCTAssertNil(DischargeCalibration.fit(points: history(voltage: nil), capacity: 864))
        XCTAssertNil(DischargeCalibration.fit(points: history(voltage: 230), capacity: 864))
        XCTAssertNil(DischargeCalibration.fit(points: history(input: 5), capacity: 864))
        XCTAssertNil(DischargeCalibration.fit(points: history(gap: 120), capacity: 864))
        XCTAssertNil(DischargeCalibration.fit(points: history(), capacity: 0))
    }

    func testCalibrationReportIncludesFitAndValidationEvidence() throws {
        let report = DischargeCalibration.evaluate(points: history(), capacity: 864)
        XCTAssertEqual(report.outcome, .accepted)
        XCTAssertEqual(report.windowCount, 16)
        XCTAssertEqual(report.runCount, 4)
        XCTAssertEqual(try XCTUnwrap(report.minimumPower), 20, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(report.maximumPower), 100, accuracy: 0.0001)
        XCTAssertEqual(report.candidate, report.model)
        XCTAssertEqual(report.model, DischargeCalibration.fit(points: history(), capacity: 864))
        XCTAssertGreaterThan(try XCTUnwrap(report.baselineError), 0)
        XCTAssertEqual(try XCTUnwrap(report.calibratedError), 0, accuracy: 0.0001)
        XCTAssertNil(report.rejectedRun)
    }

    func testCalibrationReportExplainsRejections() {
        let empty = DischargeCalibration.evaluate(points: [], capacity: 864)
        XCTAssertEqual(empty.outcome, .insufficientWindows)
        XCTAssertEqual(empty.windowCount, 0)
        XCTAssertNil(empty.model)

        let invalid = DischargeCalibration.evaluate(points: history(), capacity: 0)
        XCTAssertEqual(invalid.outcome, .invalidCapacity)

        let narrow = DischargeCalibration.evaluate(points: history(loads: [40, 40, 40, 40]), capacity: 864)
        XCTAssertEqual(narrow.outcome, .insufficientLoadSpan)
        XCTAssertEqual(narrow.windowCount, 16)
        XCTAssertNil(narrow.model)

        let unstable = DischargeCalibration.evaluate(points: history(loads: [20, 20, 20, 100]), capacity: 864)
        XCTAssertEqual(unstable.outcome, .unstableHeldOutFit)
        XCTAssertNotNil(unstable.candidate)
        XCTAssertNotNil(unstable.rejectedRun)
        XCTAssertNil(unstable.model)
    }

    func testCalibrationDoesNotAffectChargingOrMixedInput() throws {
        let model = try XCTUnwrap(DischargeCalibration.fit(points: history(), capacity: 864))
        var reading = Reading(model: "AC70P", soc: 50, acIn: 100, acOut: 0)
        reading.acInputVoltage = 230
        reading.dischargeCalibration = model
        XCTAssertNil(reading.calibratedDischargeRate)
        XCTAssertEqual(reading.eta, .toFull(minutes: 259))

        reading.acIn = 20
        reading.acOut = 100
        XCTAssertEqual(reading.eta, .toEmpty(minutes: 324))
        reading.acIn = 0
        reading.acInputVoltage = nil
        XCTAssertNil(reading.calibratedDischargeRate)
        XCTAssertEqual(reading.eta, .toEmpty(minutes: 259))
    }
}
