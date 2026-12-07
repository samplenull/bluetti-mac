import Foundation
import XCTest
@testable import BluettiCore

final class GridEventDetectorTests: XCTestCase {
    private func sample(_ detector: inout GridEventDetector, _ v: Double?, _ t: Double) -> GridEvent? {
        detector.observe(voltage: v, at: Date(timeIntervalSince1970: t),
                         confirmation: 6, maxGap: 10)
    }

    func testBaselineTransitionsAndDuration() {
        var d = GridEventDetector()
        for t in [0.0, 3, 6] { XCTAssertNil(sample(&d, 235, t)) }
        XCTAssertEqual(d.snapshot.confirmed, .online)
        XCTAssertNil(sample(&d, 0, 9))
        XCTAssertNil(sample(&d, 0, 12))
        let loss = sample(&d, 0, 15)
        XCTAssertEqual(loss?.presence, .offline)
        XCTAssertEqual(loss?.observedAt.timeIntervalSince1970, 9)
        XCTAssertNil(sample(&d, 0, 18))
        XCTAssertNil(sample(&d, 180, 21))
        XCTAssertNil(sample(&d, 180, 24))
        let restored = sample(&d, 180, 27)
        XCTAssertEqual(restored?.presence, .online)
        XCTAssertEqual(restored?.observedOutageDuration, 12)
        XCTAssertEqual(restored?.outageDurationEstimated, false)
        XCTAssertNil(sample(&d, 235, 30))
    }

    func testMissingAndTransientSamplesDoNotNotify() {
        var d = GridEventDetector()
        for t in [0.0, 3, 6] { XCTAssertNil(sample(&d, 235, t)) }
        XCTAssertNil(sample(&d, 0, 9))
        XCTAssertNil(sample(&d, nil, 12))
        XCTAssertNil(sample(&d, 0, 15))
        XCTAssertNil(sample(&d, 235, 18))
        XCTAssertNil(sample(&d, 0, 21))
        XCTAssertNil(sample(&d, 0, 40)) // gap resets confirmation
        XCTAssertNil(sample(&d, 0, 43))
        XCTAssertEqual(sample(&d, 0, 46)?.presence, .offline)
    }

    func testRestartKeepsOutageStartAsEstimate() {
        var d = GridEventDetector(snapshot: .init(confirmed: .offline,
                    outageStartedAt: Date(timeIntervalSince1970: 0)))
        XCTAssertNil(sample(&d, 240, 60))
        XCTAssertNil(sample(&d, 240, 63))
        let event = sample(&d, 240, 66)
        XCTAssertEqual(event?.presence, .online)
        XCTAssertEqual(event?.observedOutageDuration, 60)
        XCTAssertEqual(event?.outageDurationEstimated, true)
    }

    func testInitialOfflineIsSilentAndDurationUnknown() {
        var d = GridEventDetector()
        for t in [0.0, 3, 6] { XCTAssertNil(sample(&d, 0, t)) }
        XCTAssertEqual(d.snapshot.confirmed, .offline)
        XCTAssertNil(sample(&d, 240, 9))
        XCTAssertNil(sample(&d, 240, 12))
        let event = sample(&d, 240, 15)
        XCTAssertEqual(event?.presence, .online)
        XCTAssertNil(event?.observedOutageDuration)
    }

    func testMissingDuringOutagePreservesEstimatedDuration() {
        var d = GridEventDetector()
        for t in [0.0, 3, 6] { _ = sample(&d, 235, t) }
        for t in [9.0, 12, 15] { _ = sample(&d, 0, t) }
        XCTAssertNotNil(d.snapshot.outageStartedAt)
        d.interrupt()
        XCTAssertNil(sample(&d, 240, 30))
        XCTAssertNil(sample(&d, 240, 33))
        let event = sample(&d, 240, 36)
        XCTAssertEqual(event?.presence, .online)
        XCTAssertEqual(event?.observedOutageDuration, 21)
        XCTAssertEqual(event?.outageDurationEstimated, true)
    }
    func testGapBeforeLossStillRecordsObservedStart() {
        var d = GridEventDetector()
        for t in [0.0, 3, 6] { _ = sample(&d, 235, t) }
        for t in [30.0, 33, 36] { _ = sample(&d, 0, t) }
        XCTAssertEqual(d.snapshot.outageStartedAt, Date(timeIntervalSince1970: 30))
        for t in [39.0, 42] { XCTAssertNil(sample(&d, 240, t)) }
        let event = sample(&d, 240, 45)
        XCTAssertEqual(event?.observedOutageDuration, 9)
        XCTAssertEqual(event?.outageDurationEstimated, true)
        XCTAssertNil(d.snapshot.outageStartedAt)
        XCTAssertNil(d.snapshot.outageInterrupted)
        for t in [48.0, 51, 54] { _ = sample(&d, 0, t) }
        for t in [57.0, 60] { XCTAssertNil(sample(&d, 240, t)) }
        let next = sample(&d, 240, 63)
        XCTAssertEqual(next?.observedOutageDuration, 9)
        XCTAssertEqual(next?.outageDurationEstimated, false)
    }
}
