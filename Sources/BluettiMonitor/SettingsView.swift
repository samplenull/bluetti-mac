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
        case general = "General"
        case about = "About"

        var icon: String {
            switch self {
            case .station: return "bolt.batteryblock"
            case .menuBar: return "menubar.rectangle"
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
                            Text(station.encrypted == true ? "Signal \(station.rssi) dBm · encrypted, read-only"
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
            Toggle("Show estimated time remaining", isOn: $model.menuShowETA)
        } header: {
            Text("Battery and power")
        } footer: {
            Text("Adaptive displays load during passthrough and signed net power during estimated charging or discharging.")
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
            Text("Limits only affect the menu bar display. This app does not protect equipment or control the grid.")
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
            LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
            Text("Personal fork · Unofficial · GPL-2.0-or-later")
                .foregroundStyle(.secondary)
            Link("Source code", destination: URL(string: "https://github.com/samplenull/bluetti-mac")!)
            Link("Upstream project", destination: URL(string: "https://github.com/boglab33/bluetti-mac")!)
        }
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
