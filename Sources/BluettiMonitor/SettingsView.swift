// Settings window: power station, updates, menu bar, picture, login item.

import AppKit
import BluettiCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var scanning = false
    @State private var found: [FoundStation] = []
    @State private var scanError: String?
    @State private var scanned = false

    private enum Page: String, CaseIterable {
        case station = "Station"
        case menuBar = "Menu Bar"
        case charging = "Charging"
        case notifications = "Notifications"
        case general = "General"
        case about = "About"

        var icon: String {
            switch self {
            case .station: return "bolt.batteryblock"
            case .menuBar: return "menubar.rectangle"
            case .charging: return "bolt.circle"
            case .notifications: return "bell"
            case .general: return "gearshape"
            case .about: return "info.circle"
            }
        }
    }

    @State private var page: Page? = .station

    var body: some View {
        HStack(spacing: 0) {
            List(Page.allCases, id: \.self, selection: $page) { item in
                Label(item.rawValue, systemImage: item.icon)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .frame(width: 168)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text((page ?? .station).rawValue)
                    .font(.title2.weight(.semibold))
                    .padding(.horizontal, 22)
                    .padding(.top, 20)
                Form {
                    switch page ?? .station {
                    case .station: stationSettings
                    case .menuBar: menuBarSettings
                    case .charging: chargingSettings
                    case .notifications: NotificationSettingsView(service: model.telegramNotifications)
                    case .general: generalSettings
                    case .about: aboutSettings
                    }
                }
                .formStyle(.grouped)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 680, height: 520)
    }

    @ViewBuilder
    private var stationSettings: some View {
            Section("Power station") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.deviceID.isEmpty ? "Automatic" : "Bluetti \(model.deviceModel)")
                        Text(model.deviceID.isEmpty ? "Uses the first supported power station found nearby"
                                                    : (model.deviceName.isEmpty ? model.deviceID : model.deviceName))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !model.deviceID.isEmpty {
                        Button("Forget") { model.forgetStation() }
                    }
                }
            }

            Section {
                if scanning {
                    HStack { ProgressView().controlSize(.small); Text("Scanning…") }
                } else if let scanError {
                    Text("Scan failed: \(scanError)").foregroundStyle(.red)
                } else if found.isEmpty {
                    Text(scanned ? "No Bluetti power stations found" : "Press Scan to look for power stations")
                        .foregroundStyle(.secondary)
                }
                ForEach(found) { station in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(station.name)
                            Text(station.encrypted == true ? "Signal \(station.rssi) dBm · encrypted"
                                                          : "Signal \(station.rssi) dBm")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Use") { model.use(station) }
                            .disabled(station.id.uuidString == model.deviceID)
                    }
                }
            } header: {
                HStack {
                    Text("Nearby")
                    Spacer()
                    Button("Scan", action: scan).disabled(scanning)
                }
            } footer: {
                Text("The station accepts one Bluetooth connection at a time. Close the BLUETTI app before scanning.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Updates") {
                Stepper(value: $model.interval, in: 2...600, step: 1) {
                    Text("Update every \(Int(model.interval)) s")
                }
                Toggle(isOn: $model.keepConnected) {
                    Text("Stay connected")
                    Text("Faster and lighter. The BLUETTI phone app cannot connect while this is on.")
                }
            }

    }

    @ViewBuilder
    private var chargingSettings: some View {
        Section {
            Toggle(isOn: Binding(
                get: { model.adaptiveEnabled },
                set: { enabled in
                    if enabled { model.enableAdaptive() }
                    else { model.disableAdaptive() }
                }
            )) {
                Text("Adaptive charging mode")
                Text("Automatically switches between Standard and Turbo.")
            }
            .toggleStyle(.switch)
            .tint(.purple)
            .disabled(!model.adaptiveEnabled && !model.canEnableAdaptive)
            if model.adaptiveEnabled {
                LabeledContent("Current mode", value: model.isStale ? "Unavailable" : (model.reading?.chargingMode?.title ?? "Unavailable"))
                Text(model.isStale ? "Waiting for connection" : model.adaptiveStatus)
                    .font(.caption).foregroundStyle(.secondary)
            } else if !model.canEnableAdaptive {
                Text("Connect to an AC70P to enable Adaptive.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } footer: {
            Text("Adaptive stays enabled for this station across restarts and Bluetooth interruptions. Selecting a manual mode or changing the station turns it off.")
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        Section("Battery") {
            SettingsStepper("Start Turbo at or below", value: $model.adaptivePolicy.turboStartSOC,
                            in: 5...min(90, model.adaptivePolicy.turboStopSOC - 5), step: 5,
                            display: "\(model.adaptivePolicy.turboStartSOC)%")
            SettingsStepper("Return to Standard at", value: $model.adaptivePolicy.turboStopSOC,
                            in: (model.adaptivePolicy.turboStartSOC + 5)...100, step: 5,
                            display: "\(model.adaptivePolicy.turboStopSOC)%")
        }
        Section {
            SettingsStepper("Minimum voltage for Turbo", value: $model.adaptivePolicy.minimumTurboVoltage,
                            in: 160...245, display: "\(model.adaptivePolicy.minimumTurboVoltage) V")
            SettingsStepper("Wait before enabling Turbo", value: $model.adaptivePolicy.stableSeconds,
                            in: 10...600, step: 10, display: "\(model.adaptivePolicy.stableSeconds) s")
        } header: {
            Text("Grid voltage")
        } footer: {
            Text("Below the minimum voltage, charging returns to Standard immediately. Set the update interval to 10 s or less.")
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        Section {
            Button("Restore defaults") { model.adaptivePolicy = AdaptiveChargingPolicy() }
        } footer: {
            Text("If the Mac sleeps or Bluetooth disconnects, the station may keep its last mode. Adaptive is not a substitute for electrical protection.")
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var menuBarSettings: some View {
        Section("Preview") {
            HStack {
                Spacer()
                MenuBarLabel().environmentObject(model)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                Spacer()
            }
        }
        Section("Layout") {
            Picker("Layout", selection: $model.menuLayout) {
                ForEach(MenuLayout.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            Stepper(value: $model.menuTopSize, in: 9...14) {
                Text("Top / inline size: \(Int(model.menuTopSize)) pt")
            }
            Stepper(value: $model.menuBottomSize, in: 7...12) {
                Text("Power size: \(Int(model.menuBottomSize)) pt")
            }
            .disabled(model.menuLayout == .inline)
            Toggle("Color power and low battery", isOn: $model.menuColored)
            ColorPicker("Input color", selection: colorBinding($model.menuInputColor), supportsOpacity: false)
                .disabled(!model.menuColored)
            ColorPicker("Output color", selection: colorBinding($model.menuOutputColor), supportsOpacity: false)
                .disabled(!model.menuColored)
        }
        Section {
            Toggle("Show battery percentage", isOn: $model.showBatteryPercent)
            Picker("Battery icon", selection: $model.menuBatteryIcon) {
                ForEach(MenuBatteryIcon.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            Toggle("Show power", isOn: $model.showPower)
            Picker("Power display", selection: $model.menuPowerStyle) {
                ForEach(MenuPowerStyle.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .disabled(!model.showPower)
            Picker("Direction marker", selection: $model.menuMarker) {
                ForEach(MenuPowerMarker.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .disabled(!model.showPower || model.menuPowerStyle != .priority)
            Toggle("Show estimated time remaining", isOn: $model.menuShowETA)
        } header: {
            Text("Battery and power")
        } footer: {
            Text("Input first displays input power whenever it is positive; otherwise output power. Adaptive uses estimated battery activity.")
        }
        Section {
            Picker("Show voltage", selection: $model.menuVoltage) {
                ForEach(MenuVoltageStyle.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            Stepper(value: $model.voltageLow, in: 160...230, step: 1) {
                Text("Lower limit: \(Int(model.voltageLow)) V")
            }
            Stepper(value: $model.voltageHigh, in: 231...280, step: 1) {
                Text("Upper limit: \(Int(model.voltageHigh)) V")
            }
        } header: {
            Text("AC input voltage")
        } footer: {
            Text("Warning icon: red lightning for positive voltage outside limits. Zero input is shown separately in the chart. Limits also highlight chart readings; they do not control the grid.")
        }
    }

    @ViewBuilder
    private var generalSettings: some View {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(get: { model.launchAtLogin },
                                                        set: { model.launchAtLogin = $0 }))
            }
            Section("Picture in the menu") {
                Toggle(isOn: $model.downloadPhoto) {
                    Text("Official product photo")
                    Text("Downloaded once from BLUETTI’s web shop (bluettipower.com) and cached.")
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your own picture")
                        Text(model.customImage.isEmpty ? "A photo of your own station instead"
                                                       : URL(fileURLWithPath: model.customImage).lastPathComponent)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !model.customImage.isEmpty {
                        Button("Remove") { model.customImage = "" }
                    }
                    Button("Choose…", action: choosePicture)
                }
            }

    }

    private var aboutSettings: some View {
        Section("Bluetti Monitor") {
            LabeledContent("Version", value: BuildInfo.current.version)
            LabeledContent("Build", value: BuildInfo.current.build)
            LabeledContent("Revision") {
                Text(BuildInfo.current.revision).monospacedDigit().textSelection(.enabled)
            }
            LabeledContent("Built (UTC)") {
                Text(BuildInfo.current.date).textSelection(.enabled)
            }
            Text("Personal fork · Unofficial · GPL-2.0-or-later")
                .foregroundStyle(.secondary)
            Link("Source code", destination: URL(string: "https://github.com/samplenull/bluetti-mac")!)
            Link("Upstream project", destination: URL(string: "https://github.com/boglab33/bluetti-mac")!)
        }
    }

    private func colorBinding(_ hex: Binding<String>) -> Binding<Color> {
        Binding(get: { menuHexColor(hex.wrappedValue) }, set: { color in
            guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            hex.wrappedValue = String(format: "%02X%02X%02X",
                Int((min(1, max(0, rgb.redComponent)) * 255).rounded()),
                Int((min(1, max(0, rgb.greenComponent)) * 255).rounded()),
                Int((min(1, max(0, rgb.blueComponent)) * 255).rounded()))
        })
    }

    private func scan() {
        scanning = true
        scanError = nil
        found = []
        Task { @MainActor in
            do {
                found = try await BLECentral.shared.scan(seconds: 8)
            } catch {
                scanError = error.localizedDescription
            }
            scanning = false
            scanned = true
        }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.customImage = url.path
        }
    }
}


/// Keep the numeric value next to the native stepper rather than in its label.
/// SwiftUI's grouped Form otherwise distributes the label and control separately.
struct SettingsStepper<Value: Strideable>: View {
    let title: String
    @Binding var value: Value
    let bounds: ClosedRange<Value>
    let step: Value.Stride
    let display: String

    init(_ title: String, value: Binding<Value>, in bounds: ClosedRange<Value>,
         step: Value.Stride = 1, display: String) {
        self.title = title
        self._value = value
        self.bounds = bounds
        self.step = step
        self.display = display
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(display)
                .monospacedDigit()
                .fixedSize()
                .accessibilityHidden(true)
            Stepper(title, value: $value, in: bounds, step: step)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityValue(display)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
