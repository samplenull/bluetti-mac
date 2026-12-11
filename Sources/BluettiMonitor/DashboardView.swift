import AppKit
import BluettiCore
import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var model: AppModel
    @State private var visible = false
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
