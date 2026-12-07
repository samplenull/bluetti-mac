import BluettiCore
import Charts
import SwiftUI

struct VoltageChartView: View {
    let data: ChartData
    @Binding var range: Double
    let liveVoltage: Double?
    let maxGap: Double
    var lowVoltage: Double = 207
    var highVoltage: Double = 253
    var height: CGFloat = 132
    @State private var hover: HistoryPoint?

    private struct Run: Identifiable {
        let id: Int
        let points: [HistoryPoint]
    }

    var body: some View {
        let summary = summarizeVoltage(data.points)
        let runs = voltageRuns(data.points, maxGap: maxGap).enumerated().map { i, run in
            Run(id: i, points: downsample(run, maxPoints: max(2, 500 * run.count / max(data.points.count, 1))))
        }
        // Zoom into live voltage fluctuations unless measured zero requires
        // the full axis. Always include nominal voltage as a reference.
        let lower = (summary?.zeroCount ?? 0) > 0 || summary == nil
            ? 0 : max(0, floor((min(summary?.minimum ?? 230, 230) - 10) / 10) * 10)
        let upper = max(250, ceil(((summary?.maximum ?? 230) + 10) / 10) * 10)
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("AC Input Voltage").font(.headline)
                Spacer()
                Text(format(liveVoltage)).font(.headline.monospacedDigit())
                    .foregroundStyle(voltageColor(liveVoltage, normal: .primary))
            }
            HistoryRangePicker(range: $range)
            ZStack {
                chart(runs: runs, lower: lower, upper: upper)
                if summary == nil {
                    Text("No voltage data").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(height: height)
            HStack {
                stat("Min", summary?.minimum)
                Spacer()
                stat("Avg", summary?.average)
                Spacer()
                stat("Max", summary?.maximum)
                Spacer()
                VStack(alignment: .leading, spacing: 2) {
                    Text("0 V samples").foregroundStyle(.secondary)
                    Text(summary.map { "\($0.zeroCount)" } ?? "—").monospacedDigit()
                }
            }
            .font(.caption)
            Text("Positive-voltage statistics; gaps are missing data.")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .onChange(of: data.range) { _, _ in hover = nil }
    }

    private func format(_ value: Double?) -> String {
        value.map { String(format: "%.1f V", $0) } ?? "—"
    }

    private func stat(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(format(value)).monospacedDigit()
                .foregroundStyle(voltageColor(value, normal: .primary))
        }
    }

    private func voltageColor(_ voltage: Double?, normal: Color = .flowGreen) -> Color {
        if voltage == 0 { return .flowOrange }
        return isAbnormalVoltage(voltage, low: lowVoltage, high: highVoltage) ? .flowRed : normal
    }

    private func chart(runs: [Run], lower: Double, upper: Double) -> some View {
        Chart {
            ForEach(runs) { run in
                ForEach(run.points, id: \.t) { p in
                    if let v = p.voltage, let low = v.plotMinimum, let high = v.plotMaximum,
                       let avg = v.plotAverage {
                        // Use the visible axis floor, not zero, for the zoomed chart.
                        // Each continuous run has a separate series to preserve gaps.
                        AreaMark(x: .value("Time", Date(timeIntervalSince1970: p.t)),
                                 yStart: .value("Baseline", lower),
                                 yEnd: .value("Voltage", avg),
                                 series: .value("Run", "voltage-area-\(run.id)"))
                            .foregroundStyle(Color.flowGreen.opacity(0.25))
                        RuleMark(x: .value("Time", Date(timeIntervalSince1970: p.t)),
                                 yStart: .value("Min", low), yEnd: .value("Max", high))
                            .foregroundStyle((isAbnormalVoltage(v.minimum, low: lowVoltage, high: highVoltage) ||
                                              isAbnormalVoltage(v.maximum, low: lowVoltage, high: highVoltage)
                                              ? Color.flowRed : Color.flowGreen).opacity(0.35))
                        LineMark(x: .value("Time", Date(timeIntervalSince1970: p.t)),
                                 y: .value("Voltage", avg),
                                 series: .value("Run", run.id))
                            .foregroundStyle(voltageColor(avg))
                            .lineStyle(StrokeStyle(lineWidth: 1.5))
                        if run.points.count == 1 || v.zeroCount > 0 ||
                            isAbnormalVoltage(avg, low: lowVoltage, high: highVoltage) {
                            PointMark(x: .value("Time", Date(timeIntervalSince1970: p.t)),
                                      y: .value("Voltage", v.zeroCount > 0 ? 0 : avg))
                                .symbolSize(12)
                                .foregroundStyle(voltageColor(v.zeroCount > 0 ? 0 : avg))
                        }
                    }
                }
            }
            RuleMark(y: .value("Nominal", 230.0))
                .foregroundStyle(Color.secondary.opacity(0.45))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            if lowVoltage >= lower && lowVoltage <= upper {
                RuleMark(y: .value("Low limit", lowVoltage))
                    .foregroundStyle(Color.flowRed.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
            }
            if highVoltage >= lower && highVoltage <= upper {
                RuleMark(y: .value("High limit", highVoltage))
                    .foregroundStyle(Color.flowRed.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 0.75, dash: [3, 4]))
            }
            if let hover {
                RuleMark(x: .value("Time", Date(timeIntervalSince1970: hover.t)))
                    .foregroundStyle(Color.secondary.opacity(0.6))
            }
        }
        .chartXScale(domain: Date(timeIntervalSince1970: data.end - data.range)...Date(timeIntervalSince1970: data.end))
        .chartYScale(domain: lower...upper)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let voltage = value.as(Double.self) { Text("\(Int(voltage)) V").font(.caption2) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: historyTimeTicks(from: data.end - data.range, to: data.end)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisValueLabel(format: data.range > 86400 ? .dateTime.day().month(.abbreviated) : .dateTime.hour().minute(), anchor: .top)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plot = proxy.plotFrame,
                                  let at: Date = proxy.value(atX: location.x - geo[plot].origin.x) else {
                                hover = nil
                                return
                            }
                            let t = at.timeIntervalSince1970
                            let point = runs.flatMap(\.points).min { abs($0.t - t) < abs($1.t - t) }
                            hover = point.flatMap { abs($0.t - t) <= max(maxGap, data.range / 500) ? $0 : nil }
                        case .ended: hover = nil
                        }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let hover, let v = hover.voltage {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date(timeIntervalSince1970: hover.t), format: .dateTime.day().month().hour().minute())
                    Text("Avg  \(format(v.average))")
                    Text("Min  \(format(v.minimum))")
                    Text("Max  \(format(v.maximum))")
                    if v.zeroCount > 0 { Text("0 V: \(v.zeroCount) samples") }
                }
                .font(.caption.monospacedDigit())
                .padding(8)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .padding(4)
                .allowsHitTesting(false)
            }
        }
    }
}
