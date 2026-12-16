// Polls a Bluetti power station over BLE at a fixed period.

import BluettiCore
import CoreBluetooth
import Foundation

/// Runs async operations one after another (polls and output switches share one link).
@MainActor
final class SerialQueue {
    private var tail: Task<Void, Never>?

    func run<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { @MainActor () async throws -> T in
            await previous?.value
            return try await operation()
        }
        tail = Task { @MainActor in _ = await task.result }
        return try await task.value
    }
}

/// Cache an advertised or successfully negotiated mode, per peripheral.
@MainActor
enum StationEncryptionHints {
    private static func key(_ id: UUID) -> String {
        "bleEncryption." + id.uuidString
    }

    static func get(_ id: UUID) -> Bool? {
        UserDefaults.standard.object(forKey: key(id)) as? Bool
    }

    static func set(_ value: Bool, for id: UUID) {
        UserDefaults.standard.set(value, forKey: key(id))
    }

    static func clear(_ id: UUID) {
        UserDefaults.standard.removeObject(forKey: key(id))
    }
}

@MainActor
final class StationMonitor {
    struct Options {
        var deviceID: UUID?
        var model: String?
        var interval: Double
        var keepConnected: Bool
    }

    var onReading: (Reading) -> Void = { _ in }
    var onError: (String) -> Void = { _ in }
    var onAdaptiveStatus: (String) -> Void = { _ in }
    /// A station was detected automatically: (id, model, name).
    var onFound: (UUID, String, String) -> Void = { _, _, _ in }

    private var options: Options
    private let central: BLECentral
    private let queue: SerialQueue
    private var link: BLELink?
    private var profile: DeviceProfile?
    private var loopTask: Task<Void, Never>?
    private var failures = 0
    private var voltageProbeRetryAt = Date.distantPast
    private static let voltageProbeRetryDelay: TimeInterval = 30
    private var chargingModeProbeRetryAt = Date.distantPast
    private var lastChargingModeRaw: UInt16?
    private var stationETAProbeRetryAt = Date.distantPast
    private static let stationETAProbeRetryDelay: TimeInterval = 60
    private var adaptivePolicy: AdaptiveChargingPolicy?
    private var adaptiveEngine = AdaptiveChargingEngine()
    private var adaptiveRetry = AdaptiveWriteRetry()
    private var adaptiveGeneration = 0
    private var wake = false
    private var stopped = false
    /// The sleep between polls; cancelled to wake the loop early.
    private var sleeper: Task<Void, Never>?

    init(options: Options) {
        self.options = options
        central = BLECentral.shared
        queue = SerialQueue()
    }

    func start() {
        loopTask = Task { @MainActor [weak self] in await self?.loop() }
    }

    func stop() {
        stopped = true
        loopTask?.cancel()
        sleeper?.cancel()
        dropLink()
    }

    func refresh() {
        wake = true
        sleeper?.cancel()
    }

    func setAdaptivePolicy(_ policy: AdaptiveChargingPolicy?) {
        adaptivePolicy = policy
        adaptiveGeneration += 1
        adaptiveEngine.reset()
        adaptiveRetry.reset()
        refresh()
    }

    private func loop() async {
        while !stopped && !Task.isCancelled {
            let started = Date()
            _ = try? await queue.run { [weak self] in await self?.poll() }
            let interval = max(2, options.interval) * Double(min(1 + failures, 6))
            let deadline = max(started.addingTimeInterval(interval), Date().addingTimeInterval(0.5))
            // One timer until the next poll (not a wake-up every 200 ms);
            // refresh() and stop() cancel it. A little tolerance lets macOS
            // batch the wake-up with others, which saves energy.
            let delay = deadline.timeIntervalSinceNow
            if !wake && !stopped && delay > 0 {
                let sleep = Task { _ = try? await Task.sleep(for: .seconds(delay), tolerance: .milliseconds(250)) }
                sleeper = sleep
                await sleep.value
                sleeper = nil
            }
            wake = false
        }
    }

    private func dropLink() {
        link?.close()
        link = nil
    }

    private func connect() async throws {
        try await central.ready()
        var peripheral: CBPeripheral?
        var encrypted: Bool?
        if let id = options.deviceID, let hint = StationEncryptionHints.get(id) {
            encrypted = hint
            peripheral = central.knownPeripheral(id)
        }
        if peripheral == nil {
            let wanted = options.deviceID
            let found = try await central.scan(seconds: 12) { s in wanted == nil || s.id == wanted }
            guard let station = found.first(where: { wanted == nil || $0.id == wanted }) else {
                throw BLEError(wanted == nil ? "No Bluetti power station found nearby" : "Power station not found nearby")
            }
            if options.deviceID == nil || options.model == nil {
                options.deviceID = station.id
                options.model = station.model
                onFound(station.id, station.model, station.name)
            }
            peripheral = station.peripheral
            encrypted = station.encrypted
            if let encrypted { StationEncryptionHints.set(encrypted, for: station.id) }
        }
        guard let peripheral, let model = options.model, let profile = DeviceProfile(model: model) else {
            throw BLEError("Unsupported model: \(options.model ?? "unknown")")
        }
        self.profile = profile
        NSLog("[BLE-TRACE] model=%@, encrypted hint=%@", model, String(describing: encrypted))
        let link = BLELink(peripheral: peripheral, central: central, encrypted: encrypted)
        do {
            try await link.open()
        } catch {
            link.close()
            throw error
        }
        self.link = link
    }

    private func ensureLink() async throws {
        if link?.connected == true { return }
        // An unexpected disconnect invalidates the qualification window.
        // A deliberately closed link (keepConnected off) does not.
        if link != nil { adaptiveEngine.reset() }
        dropLink()
        try await connect()
    }

    private func readNow() async throws -> Reading {
        guard let link, let profile else { throw BLEError("Not connected") }
        var values: [String: FieldValue] = [:]
        for group in profile.reads {
            let payload = try await link.request(.read(group.addr, count: group.count))
            for f in group.fields {
                if let v = parseField(f, payload: payload, groupAddr: group.addr) { values[f.name] = v }
            }
        }
        StationEncryptionHints.set(link.isEncrypted, for: link.peripheral.identifier)
        var reading = Reading(profile: profile, values: values)
        if link.isEncrypted { reading.canSwitch = [] } // No encrypted output switching.
        // AC70P: upstream bluetti-bt-lib documents register 1314, 0.1 V.
        // Probe separately so an unsupported register cannot discard the core reading.
        if profile.model == "AC70P", Date() >= voltageProbeRetryAt {
            do {
                let payload = try await link.request(.read(1314, count: 1))
                guard payload.count == 2 else { throw BLEError("Invalid voltage response length") }
                let voltage = Double(Int(payload[0]) * 256 + Int(payload[1])) / 10
                guard voltage <= 300 else { throw BLEError("Voltage register returned an implausible value") }
                reading.acInputVoltage = normalizeAC70PInputVoltage(voltage)
            } catch {
                // A transient failure (including a grid transition) must not
                // disable telemetry for the rest of the application's session.
                // Keep polling power normally and retry voltage after cooldown.
                voltageProbeRetryAt = Date().addingTimeInterval(Self.voltageProbeRetryDelay)
                NSLog("[VOLTAGE-PROBE] retry in %.0f s: %@", Self.voltageProbeRetryDelay, error.localizedDescription)
                // Do not reuse a link that might still deliver a late probe response.
                dropLink()
            }
        }
        // Experimental AC70P control register: read only, isolated from core
        // telemetry and the voltage probe. Never reuse a link after a failed request.
        if profile.model == "AC70P", self.link === link, link.connected,
           Date() >= chargingModeProbeRetryAt {
            do {
                let payload = try await link.request(.read(ChargingMode.register, count: 1))
                guard payload.count == 2 else { throw BLEError("Invalid charging-mode response length") }
                let raw = (UInt16(payload[0]) << 8) | UInt16(payload[1])
                reading.chargingModeRaw = raw
                if lastChargingModeRaw != raw {
                    NSLog("[CHARGE-MODE-PROBE] register 2020 = %d (0x%04X), AC input %@",
                          Int(raw), Int(raw), formatPower(reading.acIn))
                    lastChargingModeRaw = raw
                }
            } catch {
                chargingModeProbeRetryAt = Date().addingTimeInterval(30)
                lastChargingModeRaw = nil
                NSLog("[CHARGE-MODE-PROBE] retry in 30 s: %@", error.localizedDescription)
                dropLink()
            }
        }
        return reading
    }

    /// Optional diagnostic read. Keep the core reading on failure and do not
    /// reuse a link on which a late response could still arrive. Control
    /// verification reads deliberately do not depend on this register.
    private func probeStationETA(for reading: Reading) async -> UInt16? {
        guard reading.canObserveStationDischargeETA, !stopped,
              let link, link.connected, Date() >= stationETAProbeRetryAt else { return nil }
        do {
            let payload = try await link.request(.read(Reading.stationETARegister, count: 1))
            guard payload.count == 2 else { throw BLEError("Invalid station ETA response length") }
            let raw = (UInt16(payload[0]) << 8) | UInt16(payload[1])
            guard raw <= 990 else {
                stationETAProbeRetryAt = Date().addingTimeInterval(Self.stationETAProbeRetryDelay)
                NSLog("[ETA-PROBE] unsupported runtime value %d", Int(raw))
                return nil
            }
            return raw
        } catch {
            stationETAProbeRetryAt = Date().addingTimeInterval(Self.stationETAProbeRetryDelay)
            NSLog("[ETA-PROBE] retry in %.0f s: %@", Self.stationETAProbeRetryDelay, error.localizedDescription)
            dropLink()
            return nil
        }
    }

    private func poll() async {
        guard !stopped else { return }
        do {
            try await ensureLink()
            if stopped { dropLink(); return } // stopped while connecting
            var reading = try await readNow()
            let stationETA = await probeStationETA(for: reading)
            reading.stationETARaw = stationETA
            failures = 0
            if !stopped {
                onReading(reading)
                await applyAdaptivePolicy(to: reading)
            }
        } catch {
            adaptiveEngine.reset()
            if adaptivePolicy != nil, !stopped {
                onAdaptiveStatus("Waiting for connection")
            }
            dropLink()
            // A stale mode (e.g. after a firmware update) must not prevent a fresh scan.
            if !stopped, let id = options.deviceID { StationEncryptionHints.clear(id) }
            failures += 1
            if !stopped { onError(error.localizedDescription) }
            return
        }
        if stopped || !options.keepConnected { dropLink() }
    }

    /// Runs inside the same serial queue as manual writes and polling.
    private func applyAdaptivePolicy(to reading: Reading) async {
        guard !stopped, let policy = adaptivePolicy else { return }
        guard let link, link.connected, link.isEncrypted, profile?.model == "AC70P" else {
            adaptiveEngine.reset()
            onAdaptiveStatus("Waiting for connection")
            return
        }
        adaptiveRetry.observe(reading.chargingMode)
        let decision = adaptiveEngine.evaluate(reading, policy: policy, now: Date(),
                                               pollInterval: options.interval)
        onAdaptiveStatus(decision.status)
        guard let target = decision.target, target != reading.chargingMode else { return }
        let remaining = adaptiveRetry.remaining(for: target, now: Date())
        if remaining > 0 {
            onAdaptiveStatus("Retrying \(target.title) · \(Int(ceil(remaining))) s")
            return
        }
        let generation = adaptiveGeneration
        do {
            try await link.writeAC70PChargingMode(target)
            try await Task.sleep(for: .seconds(1))
            guard !stopped, self.link === link, link.connected else {
                throw BLEError("Connection lost before charging mode could be confirmed")
            }
            let after = try await readNow()
            guard !stopped else { return }
            onReading(after)
            guard after.chargingMode == target else {
                throw BLEError("Station did not confirm the requested charging mode")
            }
            NSLog("[ADAPTIVE-CHARGE] confirmed %@", target.title)
            if adaptiveGeneration == generation {
                adaptiveRetry.reset()
                onAdaptiveStatus("\(target.title) · confirmed")
            }
        } catch {
            dropLink()
            adaptiveEngine.reset()
            if !stopped {
                NSLog("[ADAPTIVE-CHARGE] unconfirmed %@: %@", target.title, error.localizedDescription)
                if adaptiveGeneration == generation {
                    adaptiveRetry.recordFailure(for: target, now: Date())
                    onAdaptiveStatus("Waiting for connection · mode unconfirmed")
                }
                onError("Charging mode not confirmed; reconnecting")
                // The next normal poll obtains fresh telemetry before any retry.
            }
        }
    }

    /// A manual charge-mode change, serialized with all polling and controls.
    /// A fresh read before the write and another afterwards are mandatory.
    func setChargingMode(_ mode: ChargingMode) async throws {
        try await queue.run { [self] in
            do {
                guard !stopped, options.model == "AC70P" else {
                    throw BLEError("Charging-mode control is only available on AC70P")
                }
                try await ensureLink()
                guard !stopped else { throw BLEError("Monitor stopped") }
                let before = try await readNow()
                guard !stopped, let link, link.connected, link.isEncrypted,
                      profile?.model == "AC70P", let current = before.chargingMode else {
                    throw BLEError("Could not verify the current charging mode on an encrypted AC70P")
                }
                onReading(before)
                if current != mode {
                    try await link.writeAC70PChargingMode(mode)
                    try await Task.sleep(for: .seconds(1))
                    guard !stopped, self.link === link, link.connected else {
                        throw BLEError("Connection lost before charging mode could be confirmed")
                    }
                    let after = try await readNow()
                    guard !stopped else { throw BLEError("Monitor stopped") }
                    onReading(after)
                    guard after.chargingMode == mode else {
                        throw BLEError("Station did not confirm the requested charging mode")
                    }
                }
                if !options.keepConnected { dropLink() }
                refresh()
            } catch {
                dropLink()
                if !stopped {
                    onError("Charging mode not confirmed; reconnecting")
                    refresh()
                }
                throw error
            }
        }
    }

    /// Switches an output; returns true once the station reports the new state.
    func setOutput(_ output: Output, on: Bool) async throws -> Bool {
        try await queue.run { [self] in
            do {
                let fresh = link?.connected != true
                try await ensureLink()
                // A link opened by saved identifier learns that the station is
                // encrypted only from its challenge: read first, so no plain
                // write reaches an encrypted station.
                if fresh { _ = try await readNow() }
                if link?.isEncrypted == true {
                    throw BLEError("Output switching is not supported on encrypted stations yet")
                }
                guard let field = profile?.switches[output], let link else {
                    throw BLEError("\(output.rawValue.uppercased()) output cannot be switched on this model")
                }
                _ = try await link.request(.write(field.addr, value: on ? 1 : 0))
                try await Task.sleep(for: .seconds(1))
                let reading = try await readNow()
                onReading(reading)
                if !options.keepConnected { dropLink() }
                return reading.isOn(output) == on
            } catch {
                dropLink()
                throw error
            }
        }
    }
}
