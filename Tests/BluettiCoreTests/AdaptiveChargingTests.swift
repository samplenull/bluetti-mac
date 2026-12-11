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
            let r = reading(t, .standard, 190)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let r = reading(30, .standard, 190)
        XCTAssertEqual(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target, .turbo)
    }

    func testSingleVoltageFloorAndBatteryHysteresis() {
        var engine = AdaptiveChargingEngine()
        let policy = AdaptiveChargingPolicy()
        for (mode, voltage, soc, expected) in [
            (ChargingMode.turbo, 189.9, 20.0, ChargingMode.standard),
            (.turbo, 230, 80, .standard),
            (.turbo, 0, 20, .standard),
            (.silent, 190, 20, .standard)
        ] {
            let r = reading(0, mode, voltage, soc)
            XCTAssertEqual(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target, expected)
        }
        for voltage in [190.0, 230, 254] {
            let r = reading(3, .turbo, voltage, 40)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let standard = reading(6, .standard, 180)
        XCTAssertNil(engine.evaluate(standard, policy: policy, now: standard.updated, pollInterval: 3).target)
    }

    func testVoltageDipRestartsQualification() {
        var engine = AdaptiveChargingEngine()
        let policy = AdaptiveChargingPolicy()
        for t in stride(from: 0, through: 27, by: 3) {
            let r = reading(t, .standard, 195)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let dip = reading(30, .standard, 189.9)
        XCTAssertNil(engine.evaluate(dip, policy: policy, now: dip.updated, pollInterval: 3).target)
        for t in stride(from: 33, through: 60, by: 3) {
            let r = reading(t, .standard, 190)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let ready = reading(63, .standard, 230)
        XCTAssertEqual(engine.evaluate(ready, policy: policy, now: ready.updated, pollInterval: 3).target, .turbo)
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
        policy.minimumTurboVoltage = 159
        XCTAssertFalse(policy.isValid)
    }
    func testDefaultsAndLegacyMigration() throws {
        let defaults = AdaptiveChargingPolicy()
        XCTAssertEqual(defaults.minimumTurboVoltage, 190)
        XCTAssertEqual(defaults.stableSeconds, 30)
        let legacy = Data(#"{"turboStartSOC":25,"turboStopSOC":85,"turboStartVoltage":215,"turboExitVoltage":207,"silentBelowVoltage":195,"stableSeconds":120}"#.utf8)
        let migrated = try JSONDecoder().decode(AdaptiveChargingPolicy.self, from: legacy)
        XCTAssertEqual(migrated.turboStartSOC, 25)
        XCTAssertEqual(migrated.turboStopSOC, 85)
        XCTAssertEqual(migrated.minimumTurboVoltage, 190)
        XCTAssertEqual(migrated.stableSeconds, 30)
        XCTAssertTrue(migrated.isValid)
        let data = try JSONEncoder().encode(migrated)
        XCTAssertEqual(try JSONDecoder().decode(AdaptiveChargingPolicy.self, from: data), migrated)
    }

    func testAdaptiveContinuesAcrossChargingCyclesAndConnectionLoss() {
        var engine = AdaptiveChargingEngine()
        var policy = AdaptiveChargingPolicy()
        policy.turboStartSOC = 60
        let stop = reading(0, .turbo, 230, 80)
        XCTAssertEqual(engine.evaluate(stop, policy: policy, now: stop.updated, pollInterval: 3).target, .standard)

        let charged = reading(3, .standard, 230, 100)
        XCTAssertNil(engine.evaluate(charged, policy: policy, now: charged.updated, pollInterval: 3).target)
        let disconnected = reading(6, .standard, nil, 60)
        XCTAssertNil(engine.evaluate(disconnected, policy: policy, now: disconnected.updated, pollInterval: 3).target)
        engine.reset()
        for t in stride(from: 120, to: 150, by: 3) {
            let r = reading(t, .standard, 230, 60)
            XCTAssertNil(engine.evaluate(r, policy: policy, now: r.updated, pollInterval: 3).target)
        }
        let ready = reading(150, .standard, 230, 60)
        XCTAssertEqual(engine.evaluate(ready, policy: policy, now: ready.updated, pollInterval: 3).target, .turbo)
    }

    func testWriteRetryBackoffIsBoundedAndConfirmationClearsIt() {
        var retry = AdaptiveWriteRetry()
        for delay in [2.0, 4, 8, 16, 30, 30] {
            retry.recordFailure(for: .standard, now: base)
            XCTAssertEqual(retry.remaining(for: .standard, now: base), delay)
        }
        XCTAssertEqual(retry.remaining(for: .standard, now: base.addingTimeInterval(30)), 0)
        retry.observe(.turbo)
        XCTAssertEqual(retry.remaining(for: .standard, now: base), 30)
        retry.observe(.standard)
        XCTAssertEqual(retry.remaining(for: .standard, now: base), 0)
        retry.recordFailure(for: .standard, now: base)
        XCTAssertEqual(retry.remaining(for: .standard, now: base), 2)
    }

    func testFailedTurboDoesNotDelayStandard() {
        var retry = AdaptiveWriteRetry()
        retry.recordFailure(for: .turbo, now: base)
        XCTAssertEqual(retry.remaining(for: .turbo, now: base), 2)
        XCTAssertEqual(retry.remaining(for: .standard, now: base), 0)
        retry.reset()
        XCTAssertEqual(retry.remaining(for: .turbo, now: base), 0)
    }
}
