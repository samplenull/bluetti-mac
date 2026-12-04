// History chart: input (green area), output (orange area) and battery level
// (blue line), with selectable ranges from 15 minutes to seven days.

import BluettiCore
import Charts
import SwiftUI

let historyRanges: [(Double, String)] = [
    (900, "15m"), (3600, "1h"), (10800, "3h"), (43200, "12h"),
    (86400, "24h"), (259200, "3d"), (604800, "7d")
]

struct HistoryRangePicker: View {
    @Binding var range: Double

    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(historyRanges.indices, id: \.self) { i in
                Text(historyRanges[i].1).tag(historyRanges[i].0)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
    }
}

/// Shared time-axis ticks, with calendar-day labels for multi-day ranges.
func historyTimeTicks(from: Double, to: Double) -> [Date] {
    let range = to - from
    let step: Double
    switch range {
    case ...900: step = 300
    case ...3600: step = 900
    case ...10800: step = 3600
    case ...43200: step = 10800
    case ...86400: step = 21600
    case ...259200: step = 86400
    default: step = 172800
    }
    let offset = Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: to)))
    let margin = range * 0.06
    var t = ((from + margin + offset) / step).rounded(.up) * step - offset
    var ticks: [Date] = []
    while t <= to - margin {
        ticks.append(Date(timeIntervalSince1970: t))
        t += step
    }
    return ticks
}

/// What the chart shows: the points inside the range ending at `end`.
struct ChartData: Equatable {
    var points: [HistoryPoint]
    var end: Double
    var range: Double
}

struct HistoryChartView: View {
    let data: ChartData
    @Binding var range: Double
    var height: CGFloat = 130
    @State private var hover: HistoryPoint?

    private struct Run: Identifiable {
        let id: Int
        let points: [HistoryPoint]
    }

    var body: some View {
        let end = data.end
        let range = data.range
        let pts = data.points
        let maxW = niceMax(pts.map { max($0.input, $0.output) }.max() ?? 0)
        // Split at gaps first, then thin out each run for drawing.
        let runs = historyRuns(pts).enumerated().map { i, run in
            Run(id: i, points: downsample(run, maxPoints: max(2, 240 * run.count / max(pts.count, 1))))
        }

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Power").font(.headline)
                Spacer()
                legend("In", .flowGreen)
                legend("Out", .flowOrange)
                legend("Battery", .flowBlue)
            }
            HistoryRangePicker(range: $range)

            ZStack {
                chart(runs: runs, maxW: maxW, from: end - range, to: end)
                if pts.isEmpty {
                    Text("Collecting data…").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(height: height)
        }
        .onChange(of: data.range) { _, _ in hover = nil }
    }

    private func legend(_ title: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.caption)
        }
    }

    private func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }

    private func chart(runs: [Run], maxW: Double, from: Double, to: Double) -> some View {
        Chart {
            ForEach(runs) { run in
                ForEach(run.points, id: \.t) { p in
                    AreaMark(x: .value("Time", date(p.t)), y: .value("Power", p.input),
                             series: .value("Series", "in-\(run.id)"), stacking: .unstacked)
                        .foregroundStyle(Color.flowGreen.opacity(0.28))
                    LineMark(x: .value("Time", date(p.t)), y: .value("Power", p.input),
                             series: .value("Series", "in-line-\(run.id)"))
                        .foregroundStyle(Color.flowGreen)
                        .lineStyle(StrokeStyle(lineWidth: 1.6))
                    AreaMark(x: .value("Time", date(p.t)), y: .value("Power", p.output),
                             series: .value("Series", "out-\(run.id)"), stacking: .unstacked)
                        .foregroundStyle(Color.flowOrange.opacity(0.2))
                    LineMark(x: .value("Time", date(p.t)), y: .value("Power", p.output),
                             series: .value("Series", "out-line-\(run.id)"))
                        .foregroundStyle(Color.flowOrange)
                        .lineStyle(StrokeStyle(lineWidth: 1.6))
                    // battery level on the same axis: 100 % = top of the chart
                    LineMark(x: .value("Time", date(p.t)), y: .value("Power", p.soc / 100 * maxW),
                             series: .value("Series", "soc-\(run.id)"))
                        .foregroundStyle(Color.flowBlue)
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                }
            }
            if let hover {
                RuleMark(x: .value("Time", date(hover.t)))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: date(from)...date(to))
        .chartYScale(domain: 0...maxW)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, maxW / 2, maxW]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisValueLabel {
                    if let w = value.as(Double.self), w > 0 { Text(formatPower(w)).font(.caption2) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: historyTimeTicks(from: from, to: to)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                // Centered under its grid line, so the 8 % edge margin always fits it.
                AxisValueLabel(format: data.range > 86400 ? .dateTime.day().month(.abbreviated) : .dateTime.hour().minute(), anchor: .top)
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plot = proxy.plotFrame else { return }
                            let x = location.x - geo[plot].origin.x
                            guard let at: Date = proxy.value(atX: x) else { return }
                            let t = at.timeIntervalSince1970
                            hover = runs.flatMap(\.points).min { abs($0.t - t) < abs($1.t - t) }
                        case .ended:
                            hover = nil
                        }
                    }
            }
        }
        .overlay(alignment: .topTrailing) {
            if let hover { tooltip(hover) }
        }
    }

    private func tooltip(_ p: HistoryPoint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(date(p.t), format: .dateTime.day().month().hour().minute())
            Text("In \(formatPower(p.input))").foregroundStyle(Color.flowGreen)
            Text("Out \(formatPower(p.output))").foregroundStyle(Color.flowOrange)
            Text("Battery \(Int(p.soc.rounded()))%").foregroundStyle(Color.flowBlue)
        }
        .font(.caption.bold().monospacedDigit())
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .padding(4)
        .allowsHitTesting(false)
    }
}
