import XCTest
@testable import BluettiCore

final class AdaptiveChargingTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func reading(_ time: Int, _ mode: ChargingMode, _ voltage: Double?, _ soc: Double = 20) -> Reading {
        var r = Reading(model: "AC70P", updated: base.addingTimeInterval(Double(time)), soc: soc)
        r.chargingModeRaw = mode.rawValue
        r.acInputVoltage = voltage
        return r
    }

    func testStableVoltageRequiredForTurbo() {
        var engine = AdaptiveChargingEngine()
        var policy = AdaptiveChargingPolicy()
        policy.stableSeconds = 30
        for t in stride(from: 0, to: 30, by: 3) {
            let r = reading(t, .standard, 230)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let r = reading(30, .standard, 230)
        XCTAssertEqual(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target, .turbo)
    }

    func testImmediateReductionAndHysteresis() {
        var engine = AdaptiveChargingEngine()
        let policy = AdaptiveChargingPolicy()
        for (mode, v, soc, expected) in [
            (ChargingMode.turbo, 202.0, 20.0, ChargingMode.standard),
            (.standard, 190, 20, .silent),
            (.turbo, 230, 80, .standard),
            (.turbo, 254, 20, .standard)
        ] {
            let r = reading(0, mode, v, soc)
            XCTAssertEqual(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target, expected)
        }
        let r = reading(3, .silent, 198)
        XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
    }

    func testMissingStaleAndGappedDataResetStability() {
        var engine = AdaptiveChargingEngine()
        var policy = AdaptiveChargingPolicy()
        policy.stableSeconds = 30
        for t in stride(from: 0, through: 27, by: 3) {
            let r = reading(t, .standard, 230)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let missing = reading(30, .standard, nil)
        XCTAssertNil(engine.evaluate(missing, policy: policy, now: missing.updated, pollInterval: 3).target)
        let fresh = reading(33, .standard, 230)
        XCTAssertNil(engine.evaluate(fresh, policy: policy, now: fresh.updated, pollInterval: 3).target)
        let gapped = reading(75, .standard, 230)
        XCTAssertNil(engine.evaluate(gapped, policy: policy, now: gapped.updated, pollInterval: 3).target)
        XCTAssertNil(engine.evaluate(gapped, policy: policy, now: gapped.updated.addingTimeInterval(60), pollInterval: 3).target)
        XCTAssertNil(engine.evaluate(gapped, policy: policy, now: gapped.updated, pollInterval: 30).target)
    }

    func testPolicyValidation() {
        var policy = AdaptiveChargingPolicy()
        XCTAssertTrue(policy.isValid)
        policy.turboStartVoltage = policy.turboExitVoltage
        XCTAssertFalse(policy.isValid)
    }
}
