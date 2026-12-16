import AppKit
import BluettiCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @State private var visible = false
    @State private var etaDetailsExpanded = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.model.isEmpty ? "Bluetti" : "Bluetti \(model.model)")
                            .font(.largeTitle.bold())
                        Text(model.status).foregroundStyle(.secondary)
                        if model.model == "AC70P" {
                            chargingModeStatus
                        }
                    }
                    Spacer()
                    Button { openSettings() } label: { Image(systemName: "gearshape") }
                        .help("Settings").accessibilityLabel("Settings")
                }
                HStack(spacing: 12) {
                    metric("Battery", model.reading?.soc.map { "\(Int($0.rounded()))%" } ?? "—", "battery.75percent")
                    metric(etaTitle, etaValue, "clock")
                    metric("Input", formatPower(model.reading.map(\.totalIn)), "arrow.down.circle")
                    metric("Output", formatPower(model.reading.map(\.totalOut)), "arrow.up.circle")
                    metric("AC Voltage", model.reading?.acInputVoltage.map { String(format: "%.1f V", $0) } ?? "—", "bolt",
                           color: model.isStale ? .primary : model.reading?.acInputVoltage == 0 ? .flowOrange :
                            isAbnormalVoltage(model.reading?.acInputVoltage, low: model.voltageLow, high: model.voltageHigh) ? .flowRed : .primary)
                }
                .opacity(model.isStale ? 0.55 : 1)
                if model.model == "AC70P" {
                    etaDiagnostics
                }
                GroupBox("Power history") {
                    HistoryChartView(data: model.chartData(range: model.chartRange),
                                     range: $model.chartRange, height: 200)
                        .padding(8)
                }
                GroupBox {
                    VoltageChartView(data: model.chartData(range: model.voltageChartRange),
                                     range: $model.voltageChartRange,
                                     liveVoltage: model.isStale ? nil : model.reading?.acInputVoltage,
                                     maxGap: model.voltageGap,
                                     lowVoltage: model.voltageLow, highVoltage: model.voltageHigh, height: 220)
                        .padding(8)
                }
            }
            .padding(24)
        }
        .frame(minWidth: 660, minHeight: 480)
        .windowVisible($visible)
        .onChange(of: visible, initial: true) { _, value in model.dashboardVisible = value }
        .onDisappear { model.dashboardVisible = false }
    }

    private var chargingModeStatus: some View {
        let current = model.isStale ? nil : model.reading?.chargingMode
        let color: Color = current == .silent ? .blue : current == .standard ? .flowGreen :
            current == .turbo ? .orange : .secondary
        let symbol = current == .silent ? "moon.stars.fill" :
            current == .standard ? "bolt.circle.fill" : "bolt.fill"
        return HStack(spacing: 8) {
            Label(current?.title ?? "Charging mode unavailable", systemImage: symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(color)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            if model.adaptiveEnabled {
                Label("Adaptive", systemImage: "slider.horizontal.3")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Color.purple)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                Text(model.isStale ? "Waiting for connection" : model.adaptiveStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var etaModelStatus: String {
        if model.isStale { return "Waiting for fresh telemetry" }
        switch currentETA {
        case .toEmpty:
            return model.reading?.calibratedDischargeRate != nil ? "Calibrated" : "Nominal"
        case .toFull, .charged: return "Charging estimate (unchanged)"
        case nil: return "No estimate"
        }
    }

    private var etaDiagnostics: some View {
        let report = model.calibrationReport
        return GroupBox {
            DisclosureGroup(isExpanded: $etaDetailsExpanded) {
                VStack(alignment: .leading, spacing: 7) {
                    stationETAComparison
                    Divider()
                    if let report {
                        LabeledContent("Training windows", value: String(report.windowCount))
                        LabeledContent("Independent runs", value: String(report.runCount))
                        if let low = report.minimumPower, let high = report.maximumPower {
                            LabeledContent("Observed load", value: String(format: "%.1f–%.1f W", low, high))
                        }
                        if let candidate = report.candidate, let capacity = capacityWh[model.model] {
                            coefficients(candidate, capacity: capacity,
                                         label: report.model == nil ? "Rejected candidate" : "Accepted fit")
                        }
                        if let fold = report.rejectedFold, let capacity = capacityWh[model.model] {
                            coefficients(fold, capacity: capacity, label: "Rejected held-out fit")
                        }
                        if let run = report.rejectedRun {
                            LabeledContent("Rejected run (internal ID)", value: String(run))
                        }
                        if let baseline = report.baselineError, let calibrated = report.calibratedError {
                            LabeledContent("Held-out mean rate error",
                                           value: String(format: "%.1f%% → %.1f%%", baseline * 100, calibrated * 100))
                        }
                    }
                    if let updated = model.calibrationUpdatedAt {
                        LabeledContent("Last calibration", value: updated.formatted(date: .abbreviated, time: .standard))
                    }
                    Text("Effective coefficients describe reported SoC, not measured inverter efficiency. Training uses local history only.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
                .monospacedDigit()
                .padding(.top, 8)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Label("ETA model: \(etaModelStatus)", systemImage: "chart.line.uptrend.xyaxis")
                        .font(.callout.weight(.semibold))
                    if let report {
                        Text("Calibration: \(report.outcome.rawValue)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Calibration: awaiting station history")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(4)
        }
    }

    @ViewBuilder
    private var stationETAComparison: some View {
        let observation = model.isStale ? nil : model.reading?.stationDischargeETA
        LabeledContent("Station estimate", value: observation.map { formatMinutes($0.stationMinutes) } ?? "—")
        if let observation {
            LabeledContent(observation.calibrated == true ? "Calibrated estimate" : "Calculated estimate",
                           value: observation.calculatedMinutes.map { formatMinutes($0) } ?? "—")
            if let difference = observation.differenceMinutes {
                let minutes = String(format: "%+d min", difference)
                let percentage = observation.relativeDifference.map { String(format: " (%+.1f%%)", $0 * 100) } ?? ""
                LabeledContent("Difference (app − station)", value: minutes + percentage)
            }
        }
        Text("Station runtime has six-minute resolution and is currently shown only during battery-only discharge.")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func coefficients(_ fit: DischargeCalibration, capacity: Double, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            LabeledContent("Effective idle draw", value: String(format: "%.2f W", fit.intercept * capacity / 100))
            LabeledContent("Effective slope efficiency",
                           value: fit.slope > 0 ? String(format: "%.1f%%", 10000 / (capacity * fit.slope)) : "—")
            LabeledContent("Rate coefficients",
                           value: String(format: "a = %.4f, b = %.5f", fit.intercept, fit.slope))
        }
    }

    private var currentETA: Eta? {
        model.isStale ? nil : model.reading?.eta
    }

    private var etaTitle: String {
        switch currentETA {
        case .toFull: return "To full"
        case .toEmpty: return "Time left"
        default: return "Est. time"
        }
    }

    private var etaValue: String {
        switch currentETA {
        case .toFull(let minutes), .toEmpty(let minutes): return formatMinutes(minutes)
        case .charged: return "Full"
        case nil: return "—"
        }
    }

    private func metric(_ title: String, _ value: String, _ icon: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon)
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}
