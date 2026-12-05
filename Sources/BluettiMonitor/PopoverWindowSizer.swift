// MenuBarExtra may retain stale host bounds when SwiftUI content changes
// its intrinsic height. Adapt the same top-anchored AppKit sizing approach
// used by EchoChronicles; only touch the window containing this marker.
import AppKit
import SwiftUI

@MainActor
struct PopoverWindowSizer: NSViewRepresentable {
    let height: CGFloat
    let visible: Bool

    func makeNSView(context: Context) -> PopoverSizingView {
        PopoverSizingView(frame: .zero)
    }

    func updateNSView(_ view: PopoverSizingView, context: Context) {
        view.request(height: height, visible: visible)
    }

    static func dismantleNSView(_ view: PopoverSizingView, coordinator: ()) {
        view.cancel()
    }
}

@MainActor
final class PopoverSizingView: NSView {
    private var requestedHeight: CGFloat?
    private var requestedVisible = false
    private var pending: Task<Void, Never>?

    func request(height: CGFloat, visible: Bool) {
        guard height.isFinite, height > 0 else { return }
        let changed = requestedHeight.map { abs($0 - height) > 0.5 } ?? true
        guard changed || visible != requestedVisible else { return }
        requestedHeight = height
        requestedVisible = visible
        reconcile()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        reconcile()
    }

    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func reconcile() {
        cancel()
        guard requestedVisible, let window, let requestedHeight else { return }

        // Reconcile after SwiftUI has completed layout. Bounded retries
        // handle delayed AppKit host sizing without a periodic timer.
        pending = Task { @MainActor [weak self, weak window] in
            for delay in [0, 100, 250] {
                if delay == 0 {
                    await Task.yield()
                } else {
                    try? await Task.sleep(for: .milliseconds(delay))
                }
                guard !Task.isCancelled, let self, let window,
                      self.window === window, self.requestedVisible,
                      self.requestedHeight == requestedHeight else { return }
                guard window.isVisible else { continue }
                self.apply(height: requestedHeight, to: window)
            }
        }
    }

    private func apply(height: CGFloat, to window: NSWindow) {
        let frame = window.frame
        let content = window.contentRect(forFrameRect: frame)
        guard abs(content.height - height) > 0.5 else { return }

        let desiredContent = NSRect(origin: .zero,
                                    size: NSSize(width: content.width, height: height))
        let frameHeight = window.frameRect(forContentRect: desiredContent).height
        // Preserve the existing width constraints and the menu-bar anchor.
        var minimum = window.contentMinSize
        if minimum.height > height {
            minimum.height = height
            window.contentMinSize = minimum
        }
        var maximum = window.contentMaxSize
        if maximum.height < height {
            maximum.height = height
            window.contentMaxSize = maximum
        }
        let target = NSRect(x: frame.minX, y: frame.maxY - frameHeight,
                            width: frame.width, height: frameHeight)
        window.setFrame(target, display: true, animate: false)
    }
}
