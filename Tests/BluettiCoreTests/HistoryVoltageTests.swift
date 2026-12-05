import XCTest
@testable import BluettiCore

final class HistoryVoltageTests: XCTestCase {
    func testWeightedOnlineStatisticsAndZero() {
        var h = History()
        for (t, v) in [(100.0, 240.0), (103, 0), (106, 180), (109, 210), (160, 230)] {
            h.add(t: t, input: 0, output: 0, soc: 50, acInputVoltage: v)
        }
        h.add(t: 163, input: 0, output: 0, soc: 50)
        let pts = h.points(range: 86400, now: 163)
        XCTAssertEqual(pts.count, 2)
        let v = summarizeVoltage(pts)
        XCTAssertEqual(v?.onlineCount, 4)
        XCTAssertEqual(v?.zeroCount, 1)
        XCTAssertEqual(v?.minimum, 180)
        XCTAssertEqual(v?.maximum, 240)
        XCTAssertEqual(v?.average, 215)
        XCTAssertEqual(pts[0].voltage?.plotMinimum, 0)
    }

    func testMissingVoltageAndGaps() {
        var h = History()
        for (t, v) in [(100.0, 240.0), (103, 0), (109, 240), (300, 240)] {
            h.add(t: t, input: 0, output: 0, soc: 50, acInputVoltage: v)
        }
        h.add(t: 303, input: 0, output: 0, soc: 50)
        h.add(t: 306, input: 0, output: 0, soc: 50, acInputVoltage: 240)
        XCTAssertEqual(voltageRuns(h.raw, maxGap: 10).map(\.count), [1, 1, 1, 1, 1])
        XCTAssertNil(h.raw[4].voltage)
        XCTAssertEqual(h.raw[1].voltage?.plotAverage, 0)
    }

    func testOutageOnlyRangeAndRecoveryAfterMissingTelemetry() {
        var h = History()
        h.add(t: 100, input: 100, output: 100, soc: 100, acInputVoltage: 240)
        h.add(t: 103, input: 0, output: 100, soc: 99, acInputVoltage: 0)
        h.add(t: 106, input: 0, output: 100, soc: 99, acInputVoltage: 0)
        h.add(t: 109, input: 0, output: 100, soc: 99, acInputVoltage: nil)
        h.add(t: 112, input: 100, output: 100, soc: 99, acInputVoltage: 235)

        let zero = summarizeVoltage(h.raw[1...2])
        XCTAssertEqual(zero?.zeroCount, 2)
        XCTAssertNil(zero?.average)
        XCTAssertNil(zero?.minimum)
        XCTAssertNil(zero?.maximum)
        XCTAssertEqual(zero?.plotAverage, 0)
        XCTAssertNil(summarizeVoltage(h.raw[3...3]))
        XCTAssertEqual(voltageRuns(h.raw, maxGap: 10).map(\.count), [1, 2, 1])
        XCTAssertEqual(summarizeVoltage(h.raw)?.onlineCount, 2)
        XCTAssertEqual(summarizeVoltage(h.raw)?.average, 237.5)
    }

    func testAC70PNoiseFloorAndLegacyHistory() {
        XCTAssertEqual(normalizeAC70PInputVoltage(0), 0)
        XCTAssertEqual(normalizeAC70PInputVoltage(0.8), 0)
        XCTAssertEqual(normalizeAC70PInputVoltage(0.9), 0)
        XCTAssertEqual(normalizeAC70PInputVoltage(1.9), 0)
        XCTAssertEqual(normalizeAC70PInputVoltage(2), 2)
        XCTAssertEqual(normalizeAC70PInputVoltage(180), 180)

        var h = History()
        h.add(t: 100, input: 0, output: 100, soc: 95, acInputVoltage: 0.8)
        h.add(t: 103, input: 0, output: 100, soc: 95, acInputVoltage: 0.9)
        h.add(t: 106, input: 0, output: 100, soc: 95)
        h.add(t: 160, input: 100, output: 100, soc: 95, acInputVoltage: 235)
        h.add(t: 220, input: 0, output: 100, soc: 95, acInputVoltage: 0.9)
        h.normalizeLegacyAC70PNoise()
        h.normalizeLegacyAC70PNoise()
        XCTAssertEqual(h.raw[0].voltage?.zeroCount, 1)
        XCTAssertEqual(h.raw[1].voltage?.plotAverage, 0)
        XCTAssertNil(h.raw[2].voltage)
        XCTAssertEqual(h.raw[3].voltage?.average, 235)
        XCTAssertEqual(h.minutes.first?.voltage?.zeroCount, 2)
        XCTAssertNil(h.minutes.first?.voltage?.minimum)
        XCTAssertEqual(h.points(range: 86400, now: 220).last?.voltage?.zeroCount, 1)
        XCTAssertEqual(summarizeVoltage(h.raw)?.average, 235)
    }

    func testSevenDayRetentionAndLegacyPoint() throws {
        var h = History()
        for i in 0...10082 {
            h.add(t: 1000 + Double(i) * 60, input: 0, output: 0, soc: 100, acInputVoltage: 230)
        }
        let now = 1000 + 10082.0 * 60
        XCTAssertLessThanOrEqual(h.minutes.count, 10081)
        XCTAssertTrue(h.points(range: History.minutesKeep, now: now).allSatisfy { $0.t >= now - History.minutesKeep })
        let data = try JSONEncoder().encode(h)
        let restored = try JSONDecoder().decode(History.self, from: data)
        XCTAssertEqual(restored.raw, h.raw)
        let old = Data(#"{"t":123,"input":10,"output":9,"soc":100}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(HistoryPoint.self, from: old).voltage)
    }

    func testDownsamplePreservesExtremes() {
        let pts = [240.0, 170, 0, 250].enumerated().map { i, v in
            HistoryPoint(t: Double(i), input: 0, output: 0, soc: 100, voltage: VoltageSummary(sample: v))
        }
        let v = downsample(pts, maxPoints: 1).first?.voltage
        XCTAssertEqual(v?.minimum, 170)
        XCTAssertEqual(v?.maximum, 250)
        XCTAssertEqual(v?.zeroCount, 1)
    }
}
