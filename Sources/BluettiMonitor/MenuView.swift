// The menu bar window: station header, power flow, history, outputs.
//
// MenuBarExtra keeps the menu window alive while it is closed, and every
// model change would rebuild and lay out the whole menu (chart included) for
// nobody. So MenuView only takes a snapshot of what the menu shows while the
// menu is open; MenuContent is Equatable and is rebuilt only when that
// snapshot changes. With the menu closed the snapshot stays frozen and the
// menu does no work at all.

import AppKit
import BluettiCore
import SwiftUI

struct MenuBarLabel: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        MenuBarLabelContent(presentation: model.menuPresentation,
                            layout: model.menuLayout, topSize: model.menuTopSize,
                            bottomSize: model.menuBottomSize, colored: model.menuColored,
                            inputColor: model.menuInputColor, outputColor: model.menuOutputColor,
                            colorScheme: colorScheme).equatable()
    }
}

/// Redrawn only when the symbol or the text actually changes.
private struct MenuBarLabelContent: View, Equatable {
    let presentation: MenuBarPresentation
    let layout: MenuLayout
    let topSize: Double
    let bottomSize: Double
    let colored: Bool
    let inputColor: String
    let outputColor: String
    let colorScheme: ColorScheme

    private var powerColor: Color {
        guard colored else { return .primary }
        switch presentation.direction {
        case .input: return menuHexColor(inputColor)
        case .output: return menuHexColor(outputColor)
        case .neutral, .both: return .primary
        }
    }

    private var percentColor: Color {
        colored && presentation.lowBattery ? .red : .primary
    }

    var body: some View {
        // MenuBarExtra extracts Text/Image from its label rather than hosting
        // an arbitrary SwiftUI hierarchy. Render the complete label as a single
        // image, including both rows and the independent warning glyph.
        if let image = renderedImage() {
            Image(nsImage: image)
                .renderingMode(image.isTemplate ? .template : .original)
                .accessibilityLabel(presentation.text + (presentation.voltageWarning ? ", AC input voltage outside limits" : ""))
        } else {
            Text(presentation.text.isEmpty ? "—" : presentation.text)
        }
    }

    @MainActor
    private func renderedImage() -> NSImage? {
        let renderer = ImageRenderer(content: graphic
            .environment(\.colorScheme, colorScheme)
            .fixedSize())
        renderer.scale = max(2, NSScreen.main?.backingScaleFactor ?? 2)
        guard let image = renderer.nsImage, image.size.height > 0 else { return nil }
        // Keep the logical image within the status bar's available height.
        // Scaling the whole image preserves both lines, even at larger font sizes.
        if image.size.height > 20 {
            let factor = 20 / image.size.height
            image.size = NSSize(width: ceil(image.size.width * factor), height: 20)
        }
        let usesColor = presentation.voltageWarning ||
            (colored && (presentation.lowBattery || presentation.direction == .input || presentation.direction == .output))
        image.isTemplate = !usesColor
        return image
    }

    private var graphic: some View {
        HStack(spacing: 3) {
            if let station = presentation.stationIcon {
                StationStatusGlyph(state: station)
            } else if let symbol = presentation.symbol {
                Image(systemName: symbol)
            }
            if layout == .stacked, presentation.percent != nil, presentation.power != nil {
                VStack(spacing: -2) {
                    Text(presentation.percent ?? "")
                        .font(.system(size: topSize, weight: .semibold))
                        .foregroundStyle(percentColor)
                    Text(presentation.power ?? "")
                        .font(.system(size: bottomSize, weight: .medium))
                        .foregroundStyle(powerColor)
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 30)
                if let extra = presentation.extra {
                    Text(extra).font(.system(size: topSize)).monospacedDigit()
                }
            } else {
                if let percent = presentation.percent {
                    Text(percent).foregroundStyle(percentColor)
                }
                if let power = presentation.power {
                    Text(power).foregroundStyle(powerColor)
                }
                if let extra = presentation.extra { Text(extra) }
                if presentation.percent == nil && presentation.power == nil &&
                    presentation.extra == nil && !presentation.text.isEmpty {
                    Text(presentation.text)
                }
            }
            if presentation.voltageWarning {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.red)
                    .accessibilityLabel("AC input voltage outside limits")
            }
        }
        .font(.system(size: topSize, weight: .medium))
        .monospacedDigit()
        .fixedSize(horizontal: true, vertical: true)
    }
}

/// A small monochrome portable power station, rather than a Mac battery.
/// The handle and case identify the device; the display shows charge bars,
/// and the right-hand port becomes a lightning bolt while charging.
private struct StationStatusGlyph: View {
    let state: StationIconState

    var body: some View {
        Canvas { context, size in
            let ink = GraphicsContext.Shading.color(.primary)
            let outline = StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round)
            let handle = Path(roundedRect: CGRect(x: 7, y: 1, width: 8, height: 5),
                              cornerRadius: 1.5)
            context.stroke(handle, with: ink, style: outline)
            let body = Path(roundedRect: CGRect(x: 1, y: 5, width: 20, height: 11),
                            cornerRadius: 2.5)
            context.stroke(body, with: ink, style: outline)
            let display = Path(roundedRect: CGRect(x: 3.7, y: 7.5, width: 10, height: 6),
                               cornerRadius: 1)
            context.stroke(display, with: ink, lineWidth: 0.8)
            if let bars = state.bars {
                for i in 0..<bars {
                    let bar = Path(CGRect(x: 5 + CGFloat(i) * 2, y: 9, width: 1.25, height: 3))
                    context.fill(bar, with: ink)
                }
            } else {
                context.fill(Path(CGRect(x: 7.5, y: 10, width: 2.5, height: 1)), with: ink)
            }
            if state.charging {
                var bolt = Path()
                bolt.move(to: CGPoint(x: 18.4, y: 7.1))
                bolt.addLine(to: CGPoint(x: 15.2, y: 11))
                bolt.addLine(to: CGPoint(x: 17, y: 11))
                bolt.addLine(to: CGPoint(x: 16.3, y: 14))
                bolt.addLine(to: CGPoint(x: 19.4, y: 9.8))
                bolt.addLine(to: CGPoint(x: 17.6, y: 9.8))
                bolt.closeSubpath()
                context.fill(bolt, with: ink)
            } else {
                context.fill(Path(ellipseIn: CGRect(x: 15.8, y: 9, width: 1.4, height: 1.4)), with: ink)
                context.fill(Path(ellipseIn: CGRect(x: 18, y: 9, width: 1.4, height: 1.4)), with: ink)
            }
        }
        .frame(width: 22, height: 17)
    }
}

func menuHexColor(_ hex: String) -> Color {
    let value = UInt32(hex, radix: 16) ?? 0x33B873
    return Color(red: Double((value >> 16) & 255) / 255,
                 green: Double((value >> 8) & 255) / 255,
                 blue: Double(value & 255) / 255)
}

/// Everything the menu shows.
struct MenuState: Equatable {
    var title: String
    var status: String
    var picture: NSImage?
    var reading: Reading?
    var stale: Bool
    var connected: Bool
    var busy: Bool
    var animate: Bool
    var chart: ChartData
    var voltageChart: ChartData
    var voltageGap: Double
    var voltageLow: Double
    var voltageHigh: Double
}

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @State private var visible = false
    /// The last snapshot; not observed, so writing it from `body` is fine.
    @State private var cache = Cache()

    private final class Cache {
        var state: MenuState?
    }

    var body: some View {
        MenuContent(state: currentState(), model: model)
            .equatable()
            .windowVisible($visible)
            .onChange(of: visible, initial: true) { _, visible in
                model.menuVisible = visible
            }
    }

    private func currentState() -> MenuState {
        if visible || cache.state == nil {
            let state = makeState()
            cache.state = state
            return state
        }
        // Closed: keep showing the last snapshot, only stop the animation.
        var state = cache.state!
        state.animate = false
        return state
    }

    private func makeState() -> MenuState {
        return MenuState(
            title: model.model.isEmpty ? "Bluetti" : "Bluetti \(model.model)",
            status: model.status,
            picture: model.picture,
            reading: model.reading,
            stale: model.isStale,
            connected: model.connected,
            busy: model.busy,
            animate: visible,
            chart: model.chartData(range: model.chartRange),
            voltageChart: model.chartData(range: model.voltageChartRange),
            voltageGap: model.voltageGap, voltageLow: model.voltageLow, voltageHigh: model.voltageHigh)
    }
}

private struct MenuContent: View, Equatable {
    let state: MenuState
    /// For actions only. A plain reference: changes in the model do not redraw
    /// this view, only a new `state` does.
    let model: AppModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    static func == (a: MenuContent, b: MenuContent) -> Bool { a.state == b.state }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            PowerFlowView(reading: state.reading, stale: state.stale, animate: state.animate)
            HistoryChartView(data: state.chart,
                             range: Binding(get: { state.chart.range }, set: { model.chartRange = $0 }))
            // Keep the chart mounted even without voltage telemetry. In
            // particular, an outage or a range with no samples must not
            // resize the MenuBarExtra window or hide access to older history.
            Divider()
            VoltageChartView(data: state.voltageChart,
                             range: Binding(get: { state.voltageChart.range }, set: { model.voltageChartRange = $0 }),
                             liveVoltage: state.stale ? nil : state.reading?.acInputVoltage,
                             maxGap: state.voltageGap,
                             lowVoltage: state.voltageLow, highVoltage: state.voltageHigh)
            if let mode = state.reading?.acMode {
                row("AC mode", acModeNames[mode] ?? mode)
            }
            Divider()
            outputs
            Divider()
            HStack(spacing: 14) {
                Button {
                    openWindow(id: "dashboard")
                    NSApp.activate(ignoringOtherApps: true)
                } label: { Image(systemName: "chart.xyaxis.line") }
                    .help("Dashboard").accessibilityLabel("Dashboard")
                Spacer()
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                } label: { Image(systemName: "gearshape") }
                    .help("Settings").accessibilityLabel("Settings")
                Button {
                    NSApp.terminate(nil)
                } label: { Image(systemName: "power") }
                    .help("Quit").accessibilityLabel("Quit")
            }
            .font(.system(size: 15))
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        // The system's translucent menu window can leave unpainted areas
        // during layout changes. Paint the content with a semantic window
        // background rather than relying entirely on the window material.
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Group {
                if let picture = state.picture {
                    Image(nsImage: picture).resizable().scaledToFit()
                } else {
                    Image(systemName: "bolt.batteryblock.fill")
                        .resizable().scaledToFit()
                        .padding(10)
                        .foregroundStyle(Color.flowGreen)
                }
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(state.title).font(.headline)
                Text(state.status).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
        .font(.callout)
    }

    private var outputs: some View {
        VStack(spacing: 8) {
            ForEach([Output.ac, .dc], id: \.self) { output in
                if state.reading?.canSwitch.contains(output) ?? true {
                    // Label on the left, switch on the right edge, like the rows above.
                    HStack {
                        Text(output == .ac ? "AC output" : "DC / USB output")
                        Spacer()
                        Toggle(output == .ac ? "AC output" : "DC / USB output", isOn: binding(output))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(state.reading == nil || !state.connected || state.busy)
                    }
                }
            }
        }
    }

    private func binding(_ output: Output) -> Binding<Bool> {
        Binding(
            get: { state.reading?.isOn(output) ?? false },
            set: { on in
                // Turning an output off cuts power to whatever is plugged in
                // (maybe this Mac, or the Wi-Fi router), so ask first.
                if !on && !confirmOff(output) { return }
                model.setOutput(output, on: on)
            })
    }

    private func confirmOff(_ output: Output) -> Bool {
        let name = output == .ac ? "AC" : "DC / USB"
        let sockets = output == .ac ? "AC sockets" : "12 V and USB ports"
        let now = formatPower(output == .ac ? state.reading?.acOut : state.reading?.dcOut)
        let alert = NSAlert()
        alert.messageText = "Turn off \(name) output?"
        alert.informativeText = "Everything plugged into the \(sockets) loses power (now \(now))."
        alert.addButton(withTitle: "Turn Off")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
