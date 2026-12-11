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

/// Bold portable power-station silhouette with four large charge segments.
/// The charge level is the only dynamic detail inside the icon.
private struct StationStatusGlyph: View {
    let state: StationIconState

    var body: some View {
        Canvas { context, _ in
            let ink = GraphicsContext.Shading.color(.primary)
            let outline = StrokeStyle(lineWidth: 1.65, lineCap: .round, lineJoin: .round)
            var handle = Path()
            handle.move(to: CGPoint(x: 9, y: 5.8))
            handle.addLine(to: CGPoint(x: 9, y: 3.2))
            handle.addQuadCurve(to: CGPoint(x: 11, y: 1.6), control: CGPoint(x: 9, y: 1.6))
            handle.addLine(to: CGPoint(x: 17, y: 1.6))
            handle.addQuadCurve(to: CGPoint(x: 19, y: 3.2), control: CGPoint(x: 19, y: 1.6))
            handle.addLine(to: CGPoint(x: 19, y: 5.8))
            context.stroke(handle, with: ink, style: outline)
            let body = Path(roundedRect: CGRect(x: 1.6, y: 5.8, width: 24.8, height: 12.4),
                            cornerRadius: 2.8)
            context.stroke(body, with: ink, style: outline)
            if let bars = state.bars {
                for i in 0..<bars {
                    let bar = Path(roundedRect: CGRect(x: 4.4 + CGFloat(i) * 5.1,
                                                        y: 8.5, width: 4, height: 7),
                                   cornerRadius: 0.8)
                    context.fill(bar, with: ink)
                }
            } else {
                let dash = Path(roundedRect: CGRect(x: 11, y: 11.3, width: 6, height: 1.6),
                                cornerRadius: 0.8)
                context.fill(dash, with: ink)
            }
        }
        .frame(width: 28, height: 20)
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
    var adaptiveEnabled: Bool
    var canEnableAdaptive: Bool
    var adaptiveStatus: String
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
            .background {
                GeometryReader { geometry in
                    PopoverWindowSizer(height: geometry.size.height, visible: visible)
                }
            }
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
            adaptiveEnabled: model.adaptiveEnabled,
            canEnableAdaptive: model.canEnableAdaptive,
            adaptiveStatus: model.adaptiveStatus,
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
            VStack(alignment: .leading, spacing: 6) {
                header
                Divider()
                PowerFlowView(reading: state.reading, stale: state.stale, animate: state.animate)
            }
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
            if state.reading?.model == "AC70P" || state.adaptiveEnabled {
                chargingModeControl
            }
            if let mode = state.reading?.acMode {
                row("AC mode", acModeNames[mode] ?? mode)
            }
            if let reading = state.reading, !reading.canSwitch.isEmpty {
                Divider()
                outputs
            }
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

    }

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                if let picture = state.picture {
                    Image(nsImage: picture).resizable().scaledToFit()
                } else {
                    Image(systemName: "bolt.batteryblock.fill")
                        .resizable().scaledToFit()
                        .padding(7)
                        .foregroundStyle(Color.flowGreen)
                }
            }
            .frame(width: 48, height: 48)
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

    private var chargingModeControl: some View {
        let current = state.stale || !state.connected ? nil : state.reading?.chargingMode
        let unavailable = current == nil || state.busy
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Charging mode").font(.subheadline.weight(.semibold))
                Spacer()
                if state.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Text(current?.title ?? "Unavailable")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                ForEach([ChargingMode.silent, .standard, .turbo], id: \.rawValue) { mode in
                    chargingModeTile(
                        title: mode.title,
                        symbol: mode == .silent ? "moon.stars.fill" : mode == .standard ? "bolt.circle.fill" : "bolt.fill",
                        tint: mode == .silent ? .blue : mode == .standard ? .flowGreen : .orange,
                        selected: current == mode
                    ) {
                        model.setChargingMode(mode)
                    }
                    .disabled(unavailable)
                }
            }
            adaptiveControl
        }
    }

    private var adaptiveControl: some View {
        let enabled = state.adaptiveEnabled
        let description = enabled
            ? (!state.connected || state.stale ? "Waiting for connection" : state.adaptiveStatus)
            : "Automatic Standard / Turbo"
        return HStack(spacing: 10) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(Color.purple)
                .frame(width: 34, height: 34)
                .background(Color.purple.opacity(enabled ? 0.16 : 0.08),
                            in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Adaptive charging")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(enabled ? Color.purple : Color.primary)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            Toggle("Adaptive charging", isOn: Binding(
                get: { state.adaptiveEnabled },
                set: { value in
                    if value { model.enableAdaptive() }
                    else { model.disableAdaptive() }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(.purple)
            .disabled(!enabled && !state.canEnableAdaptive)
            .help(enabled ? "Stop automatic charging control" : "Enable automatic charging control")
        }
        .padding(9)
        .background(Color.purple.opacity(enabled ? 0.11 : 0.035),
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(Color.purple.opacity(enabled ? 0.72 : 0.18),
                              lineWidth: enabled ? 1.5 : 1)
        }
        .animation(.easeOut(duration: 0.15), value: enabled)
    }

    private func chargingModeTile(title: String, symbol: String, tint: Color, selected: Bool,
                                  action: @escaping () -> Void) -> some View {
        ChargingModeTile(title: title, symbol: symbol, tint: tint, selected: selected, action: action)
    }

    private var outputs: some View {
        VStack(spacing: 8) {
            ForEach([Output.ac, .dc], id: \.self) { output in
                if state.reading?.canSwitch.contains(output) == true {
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

private struct ChargingModeTile: View {
    let title: String
    let symbol: String
    let tint: Color
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    private var highlighted: Bool { selected || (hovered && isEnabled) }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(height: 28)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(highlighted ? tint : Color.secondary)
                    .lineLimit(1)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11))
                    .foregroundStyle(selected ? tint : Color.secondary)
                    .opacity(selected ? 1 : 0.25)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(tint.opacity(selected ? 0.17 : highlighted ? 0.10 : 0.035),
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(tint.opacity(selected ? 1 : highlighted ? 0.55 : 0.18),
                                  lineWidth: selected ? 1.5 : 1)
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.5)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: highlighted)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
    }
}
