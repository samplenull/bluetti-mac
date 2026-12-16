// App state: settings, the station monitor, the latest reading and the history.

import AppKit
import BluettiCore
import Combine
import Foundation
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    let telegramNotifications = TelegramNotifications()

    // MARK: Settings (UserDefaults)

    @Published var deviceID: String { didSet { save("deviceID", deviceID); if oldValue != deviceID { scheduleRestart(stationChanged: true) } } }
    @Published var deviceModel: String { didSet { save("deviceModel", deviceModel); if oldValue != deviceModel { scheduleRestart(stationChanged: true) } } }
    @Published var deviceName: String { didSet { save("deviceName", deviceName) } }
    @Published var interval: Double { didSet { save("interval", interval); if oldValue != interval { scheduleRestart() } } }
    @Published var keepConnected: Bool { didSet { save("keepConnected", keepConnected); if oldValue != keepConnected { scheduleRestart() } } }
    @Published var showPower: Bool { didSet { save("showPower", showPower) } }
    @Published var showBatteryPercent: Bool { didSet { save("showBatteryPercent", showBatteryPercent) } }
    @Published var menuPowerStyle: MenuPowerStyle { didSet { save("menuPowerStyle", menuPowerStyle.rawValue) } }
    @Published var menuBatteryIcon: MenuBatteryIcon { didSet { save("menuBatteryIcon", menuBatteryIcon.rawValue) } }
    @Published var menuVoltage: MenuVoltageStyle { didSet { save("menuVoltage", menuVoltage.rawValue) } }
    @Published var voltageLow: Double { didSet { save("voltageLow", voltageLow) } }
    @Published var voltageHigh: Double { didSet { save("voltageHigh", voltageHigh) } }
    @Published var menuShowETA: Bool { didSet { save("menuShowETA", menuShowETA) } }
    @Published var menuLayout: MenuLayout { didSet { save("menuLayout", menuLayout.rawValue) } }
    @Published var menuMarker: MenuPowerMarker { didSet { save("menuMarker", menuMarker.rawValue) } }
    @Published var menuTopSize: Double { didSet { save("menuTopSize", menuTopSize) } }
    @Published var menuBottomSize: Double { didSet { save("menuBottomSize", menuBottomSize) } }
    @Published var menuColored: Bool { didSet { save("menuColored", menuColored) } }
    @Published var menuInputColor: String { didSet { save("menuInputColor", menuInputColor) } }
    @Published var menuOutputColor: String { didSet { save("menuOutputColor", menuOutputColor) } }
    @Published var downloadPhoto: Bool { didSet { save("downloadPhoto", downloadPhoto); loadPicture() } }
    @Published var customImage: String { didSet { save("customImage", customImage); loadPicture() } }
    @Published var chartRange: Double { didSet { save("chartRange", chartRange) } }
    @Published var voltageChartRange: Double { didSet { save("voltageChartRange", voltageChartRange) } }

    @Published var adaptivePolicy = AdaptiveChargingPolicy() {
        didSet {
            if let data = try? JSONEncoder().encode(adaptivePolicy) { save("adaptiveChargingPolicy", data) }
            if adaptiveEnabled { monitor?.setAdaptivePolicy(adaptivePolicy) }
        }
    }
    // The saved station identifier is the opt-in, not a separate global flag.
    private static let adaptiveStationKey = "adaptiveChargingStationID"
    @Published private(set) var adaptiveEnabled = false
    @Published private(set) var adaptiveStatus = "Off"

    // MARK: State

    @Published private(set) var reading: Reading?
    @Published private(set) var connected = false
    @Published private(set) var error: String?
    @Published private(set) var starting = true
    @Published private(set) var history = History()
    @Published private(set) var picture: NSImage?
    @Published private(set) var busy = false
    /// Ticks every 5 s while the menu is open, so "updated N s ago" and
    /// staleness stay current. Nothing shows it while the menu is closed.
    @Published private(set) var now = Date()

    /// Set by the menu window. Not published: the menu reads it, it does not
    /// need to redraw for it.
    var menuVisible = false {
        didSet { if menuVisible && !oldValue { now = Date() } }
    }

    var dashboardVisible = false {
        didSet { if dashboardVisible && !oldValue { now = Date() } }
    }

    private var monitor: StationMonitor?
    private var restartTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var ticks = 0
    private var batteryActivity: MenuBatteryActivity = .idle
    private var calibrationStationID: String?
    private(set) var calibrationUpdatedAt: Date?
    private(set) var calibrationReport: DischargeCalibration.Report?
    private var keepMonitor = false
    /// What `loadPicture` last loaded (custom file / photo setting / model),
    /// so readings do not reload or re-download it every few seconds.
    private var pictureKey: String?

    private init() {
        let d = UserDefaults.standard
        // Migrate the previous prototype defaults once, without changing history.
        if !d.bool(forKey: "compactMenuMigration") {
            if d.string(forKey: "menuPowerStyle") == nil || d.string(forKey: "menuPowerStyle") == MenuPowerStyle.adaptive.rawValue {
                d.set(MenuPowerStyle.priority.rawValue, forKey: "menuPowerStyle")
            }
            if d.string(forKey: "menuBatteryIcon") == nil || d.string(forKey: "menuBatteryIcon") == MenuBatteryIcon.active.rawValue {
                d.set(MenuBatteryIcon.never.rawValue, forKey: "menuBatteryIcon")
            }
            if d.string(forKey: "menuVoltage") == nil || d.string(forKey: "menuVoltage") == MenuVoltageStyle.always.rawValue {
                d.set(MenuVoltageStyle.warning.rawValue, forKey: "menuVoltage")
            }
            d.set(true, forKey: "compactMenuMigration")
        }
        d.register(defaults: ["interval": 3.0, "keepConnected": true, "showPower": true,
                              "downloadPhoto": false, "chartRange": 3600.0,
                              "voltageChartRange": 3600.0, "showBatteryPercent": true,
                              "menuPowerStyle": MenuPowerStyle.priority.rawValue,
                              "menuBatteryIcon": MenuBatteryIcon.never.rawValue,
                              "menuVoltage": MenuVoltageStyle.warning.rawValue,
                              "menuLayout": MenuLayout.stacked.rawValue, "menuMarker": MenuPowerMarker.none.rawValue,
                              "menuTopSize": 11.0, "menuBottomSize": 9.0, "menuColored": true,
                              "menuInputColor": "33B873", "menuOutputColor": "F29C42",
                              "voltageLow": 207.0, "voltageHigh": 253.0, "menuShowETA": false])
        deviceID = d.string(forKey: "deviceID") ?? ""
        deviceModel = d.string(forKey: "deviceModel") ?? ""
        deviceName = d.string(forKey: "deviceName") ?? ""
        interval = d.double(forKey: "interval")
        keepConnected = d.bool(forKey: "keepConnected")
        showPower = d.bool(forKey: "showPower")
        showBatteryPercent = d.bool(forKey: "showBatteryPercent")
        menuPowerStyle = MenuPowerStyle(rawValue: d.string(forKey: "menuPowerStyle") ?? "") ?? .adaptive
        menuBatteryIcon = MenuBatteryIcon(rawValue: d.string(forKey: "menuBatteryIcon") ?? "") ?? .active
        menuVoltage = MenuVoltageStyle(rawValue: d.string(forKey: "menuVoltage") ?? "") ?? .always
        voltageLow = min(230, max(160, d.double(forKey: "voltageLow")))
        voltageHigh = max(231, min(280, d.double(forKey: "voltageHigh")))
        menuShowETA = d.bool(forKey: "menuShowETA")
        menuLayout = MenuLayout(rawValue: d.string(forKey: "menuLayout") ?? "") ?? .stacked
        menuMarker = MenuPowerMarker(rawValue: d.string(forKey: "menuMarker") ?? "") ?? .none
        menuTopSize = min(14, max(9, d.double(forKey: "menuTopSize")))
        menuBottomSize = min(12, max(7, d.double(forKey: "menuBottomSize")))
        menuColored = d.bool(forKey: "menuColored")
        menuInputColor = d.string(forKey: "menuInputColor") ?? "33B873"
        menuOutputColor = d.string(forKey: "menuOutputColor") ?? "F29C42"
        downloadPhoto = d.bool(forKey: "downloadPhoto")
        customImage = d.string(forKey: "customImage") ?? ""
        chartRange = d.double(forKey: "chartRange")
        voltageChartRange = d.double(forKey: "voltageChartRange")

        let savedPolicyData = d.data(forKey: "adaptiveChargingPolicy")
        let savedPolicy = savedPolicyData.flatMap { try? JSONDecoder().decode(AdaptiveChargingPolicy.self, from: $0) }
        if let savedPolicy, savedPolicy.isValid {
            adaptivePolicy = savedPolicy
        }
        let savedAdaptiveStation = d.string(forKey: Self.adaptiveStationKey).flatMap { UUID(uuidString: $0) }
        if let selected = UUID(uuidString: deviceID), selected == savedAdaptiveStation,
           deviceModel == "AC70P", savedPolicyData == nil || savedPolicy?.isValid == true {
            adaptiveEnabled = true
            adaptiveStatus = "Waiting for connection"
        } else {
            // Never carry an opt-in to a different or unknown station.
            d.removeObject(forKey: Self.adaptiveStationKey)
        }
        loadHistory()
        history.setDevice(deviceID)
        startMonitor()
        loadPicture()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5), tolerance: .seconds(1))
                guard let self else { return }
                if self.menuVisible || self.dashboardVisible { self.now = Date() }
                self.telegramNotifications.pump()
                self.telegramNotifications.pollCommands { [weak self] in
                    guard let self else {
                        return TelegramMessageFormatter.status(reading: nil, stale: true, test: false)
                    }
                    // UI clock does not advance while all windows are closed.
                    let stale = !self.connected || (self.reading.map {
                        Date().timeIntervalSince($0.updated) > max(30, self.interval * 5)
                    } ?? true)
                    let config = self.telegramNotifications.config
                    return TelegramMessageFormatter.status(reading: self.reading, stale: stale,
                                                           test: false, adaptive: self.adaptiveEnabled,
                                                           warningPercent: config.warningPercent,
                                                           criticalPercent: config.criticalPercent)
                }
                self.ticks += 1
                if self.ticks % 60 == 0 { self.saveHistory() } // every 5 minutes
            }
        }
    }

    private func save(_ key: String, _ value: Any) {
        UserDefaults.standard.set(value, forKey: key)
    }

    // MARK: Monitor

    private func startMonitor() {
        let monitor = StationMonitor(options: .init(
            deviceID: UUID(uuidString: deviceID),
            model: deviceModel.isEmpty ? nil : deviceModel,
            interval: interval,
            keepConnected: keepConnected))
        monitor.onReading = { [weak self, weak monitor] reading in
            guard let self, let monitor, monitor === self.monitor else { return }
            // Assign only what changed: every assignment to a @Published
            // property notifies the views, even with the same value.
            if self.starting { self.starting = false }
            if !self.connected { self.connected = true }
            if self.error != nil { self.error = nil }
            self.batteryActivity = MenuBatteryActivity.next(previous: self.batteryActivity, reading: reading)
            if self.history.device != self.deviceID { self.history.setDevice(self.deviceID) }
            let accepted = self.history.add(t: reading.updated.timeIntervalSince1970, input: reading.totalIn,
                                            output: reading.totalOut, soc: reading.soc ?? 0,
                                            acInputVoltage: reading.acInputVoltage)
            var calibratedReading = reading
            calibratedReading.dischargeCalibration = self.calibration(for: reading)
            if accepted {
                self.history.attachDischargeETA(calibratedReading.stationDischargeETA,
                                                at: reading.updated.timeIntervalSince1970)
            }
            self.reading = calibratedReading
            self.telegramNotifications.observe(calibratedReading, stationID: self.deviceID, interval: self.interval,
                                               activity: self.batteryActivity)
            self.loadPicture() // no-op unless the model became known
        }
        monitor.onError = { [weak self, weak monitor] message in
            guard let self, let monitor, monitor === self.monitor else { return }
            if self.starting { self.starting = false }
            if self.connected { self.connected = false }
            if self.error != message { self.error = message }
            self.telegramNotifications.interrupt()
        }
        monitor.onAdaptiveStatus = { [weak self, weak monitor] status in
            guard let self, let monitor, monitor === self.monitor, self.adaptiveEnabled else { return }
            if self.adaptiveStatus != status { self.adaptiveStatus = status }
        }
        // Remember the auto-detected station. The running monitor already
        // uses it, so this change does not restart it.
        monitor.onFound = { [weak self, weak monitor] id, model, name in
            guard let self, let monitor, monitor === self.monitor else { return }
            self.keepMonitor = true
            self.deviceName = name
            self.deviceModel = model
            self.deviceID = id.uuidString
            self.keepMonitor = false
            self.loadPicture()
        }
        self.monitor = monitor
        starting = true
        if adaptiveEnabled {
            adaptiveStatus = "Waiting for connection"
            monitor.setAdaptivePolicy(adaptivePolicy)
        }
        monitor.start()
    }

    /// Refit at most once per 15 minutes of fresh telemetry, including on startup.
    /// History and the in-memory cache belong only to the selected station.
    private func calibration(for reading: Reading) -> DischargeCalibration? {
        guard reading.model == "AC70P", !deviceID.isEmpty, history.device == deviceID,
              let capacity = capacityWh[reading.model] else { return nil }
        if calibrationStationID != deviceID {
            calibrationStationID = deviceID
            calibrationUpdatedAt = nil
            calibrationReport = nil
        }
        if let last = calibrationUpdatedAt {
            let elapsed = reading.updated.timeIntervalSince(last)
            if elapsed >= 0 && elapsed < 900 { return calibrationReport?.model }
        }
        calibrationUpdatedAt = reading.updated
        let now = reading.updated.timeIntervalSince1970
        let points = history.minutes.filter { $0.t >= now - History.minutesKeep && $0.t <= now }
        calibrationReport = DischargeCalibration.evaluate(points: points, capacity: capacity)
        return calibrationReport?.model
    }

    /// Several settings usually change together (id + model), so debounce.
    private func scheduleRestart(stationChanged: Bool = false) {
        guard !keepMonitor else { return }
        if stationChanged {
            calibrationStationID = nil
            calibrationUpdatedAt = nil
            calibrationReport = nil
            disableAdaptive()
        } else if adaptiveEnabled {
            adaptiveStatus = "Waiting for connection"
        }
        // Stop the previous monitor before the debounce so no new commands
        // can target the old station or use the old connection settings.
        if let monitor {
            self.monitor = nil
            monitor.stop()
            telegramNotifications.interrupt()
        }
        batteryActivity = .idle
        reading = nil
        connected = false
        error = nil
        starting = true
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self, !Task.isCancelled else { return }
            self.restartTask = nil
            self.startMonitor()
            self.loadPicture()
        }
    }

    func refresh() {
        monitor?.refresh()
    }

    func forgetStation() {
        if let id = UUID(uuidString: deviceID) { StationEncryptionHints.clear(id) }
        deviceName = ""
        deviceModel = ""
        deviceID = ""
    }

    func use(_ station: FoundStation) {
        if let encrypted = station.encrypted {
            StationEncryptionHints.set(encrypted, for: station.id)
        } else {
            StationEncryptionHints.clear(station.id)
        }
        deviceName = station.name
        deviceModel = station.model
        deviceID = station.id.uuidString
    }

    func setOutput(_ output: Output, on: Bool) {
        guard let monitor, !busy else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            let name = output == .ac ? "AC" : "DC / USB"
            do {
                let ok = try await monitor.setOutput(output, on: on)
                if !ok { showAlert("The power station did not confirm switching \(name) \(on ? "on" : "off").") }
            } catch {
                showAlert("Could not switch the \(name) output: \(error.localizedDescription)")
            }
        }
    }

    var canEnableAdaptive: Bool {
        guard !busy, !adaptiveEnabled, connected, let reading,
              deviceModel == "AC70P", UUID(uuidString: deviceID) != nil,
              reading.model == "AC70P", reading.chargingMode != nil,
              Date().timeIntervalSince(reading.updated) <= max(30, interval * 5),
              adaptivePolicy.isValid, monitor != nil else { return false }
        return true
    }

    func enableAdaptive() {
        guard canEnableAdaptive, let monitor, let id = UUID(uuidString: deviceID) else { return }
        save(Self.adaptiveStationKey, id.uuidString)
        adaptiveEnabled = true
        adaptiveStatus = "Waiting for fresh grid data"
        monitor.setAdaptivePolicy(adaptivePolicy)
    }

    func disableAdaptive() {
        UserDefaults.standard.removeObject(forKey: Self.adaptiveStationKey)
        monitor?.setAdaptivePolicy(nil)
        adaptiveEnabled = false
        adaptiveStatus = "Off"
    }

    func setChargingMode(_ mode: ChargingMode) {
        guard let monitor, !busy, connected, let reading,
              reading.model == "AC70P", reading.chargingMode != nil,
              Date().timeIntervalSince(reading.updated) <= max(30, interval * 5),
              adaptiveEnabled || reading.chargingMode != mode else { return }
        disableAdaptive()
        busy = true
        Task { @MainActor in
            defer { busy = false }
            guard self.monitor === monitor else { return }
            do {
                try await monitor.setChargingMode(mode)
            } catch {
                if self.monitor === monitor {
                    showAlert("Could not confirm charging mode \(mode.title): \(error.localizedDescription)")
                }
            }
        }
    }

    private func showAlert(_ text: String) {
        let alert = NSAlert()
        alert.messageText = "Bluetti Monitor"
        alert.informativeText = text
        alert.runModal()
    }

    // MARK: Derived state

    var model: String { reading?.model ?? (deviceModel.isEmpty ? "" : deviceModel) }

    var isStale: Bool {
        guard let reading, connected else { return true }
        return now.timeIntervalSince(reading.updated) > max(30, interval * 5)
    }

    var status: String {
        if starting && reading == nil { return "Connecting…" }
        let age = reading.map { formatAge(now.timeIntervalSince($0.updated)) }
        if !connected {
            let base = error ?? "Not connected"
            return age.map { "\(base) · last data \($0)" } ?? base
        }
        return "Updated \(age ?? "—")"
    }

    private func formatAge(_ s: TimeInterval) -> String {
        if s < 60 { return "\(max(0, Int(s.rounded()))) s ago" }
        if s < 3600 { return "\(Int((s / 60).rounded())) min ago" }
        return "\(Int((s / 3600).rounded())) h ago"
    }

    var menuPresentation: MenuBarPresentation {
        MenuBarPresentation(
            reading: reading, connected: connected && (reading.map {
                Date().timeIntervalSince($0.updated) <= max(30, interval * 5)
            } ?? false), activity: batteryActivity, showPower: showPower,
            showPercent: showBatteryPercent, powerStyle: menuPowerStyle, batteryIcon: menuBatteryIcon,
            voltageStyle: menuVoltage, lowVoltage: voltageLow, highVoltage: voltageHigh,
            showETA: menuShowETA, marker: menuMarker)
    }

    func chartData(range: Double) -> ChartData {
        let end = max(now.timeIntervalSince1970, reading?.updated.timeIntervalSince1970 ?? 0)
        return ChartData(points: history.points(range: range, now: end), end: end, range: range)
    }

    var voltageGap: Double {
        voltageChartRange <= History.rawKeep ? max(10, interval * 3) : max(90, interval * 3)
    }

    // MARK: Picture

    /// The user's own file, the official product photo (downloaded once,
    /// cached), or nil for the built-in symbol.
    func loadPicture() {
        let model = self.model
        // Called on every reading: do nothing unless something it depends on changed.
        let key = "\(customImage)|\(downloadPhoto)|\(model)"
        guard key != pictureKey else { return }
        pictureKey = key
        if !customImage.isEmpty, let image = NSImage(contentsOfFile: customImage) {
            picture = image
            return
        }
        if picture != nil { picture = nil }
        guard downloadPhoto, !model.isEmpty, Photos.available(for: model) else { return }
        Task { @MainActor in
            let image = await Photos.photo(for: model)
            if self.model == model && self.downloadPhoto && self.customImage.isEmpty { picture = image }
        }
    }

    // MARK: History file

    private var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BluettiMonitorPersonal/history.json")
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              var loaded = try? JSONDecoder().decode(History.self, from: data) else { return }
        loaded.trim(now: Date().timeIntervalSince1970)
        if deviceModel == "AC70P", !deviceID.isEmpty, loaded.device == deviceID {
            loaded.normalizeLegacyAC70PNoise()
        }
        history = loaded
    }

    func saveHistory() {
        let url = historyURL
        guard let data = try? JSONEncoder().encode(history) else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    func saveHistoryNow() {
        guard let data = try? JSONEncoder().encode(history) else { return }
        try? FileManager.default.createDirectory(at: historyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: historyURL, options: .atomic)
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                showAlert("Could not change “Launch at login”: \(error.localizedDescription)")
            }
            objectWillChange.send()
        }
    }
}
