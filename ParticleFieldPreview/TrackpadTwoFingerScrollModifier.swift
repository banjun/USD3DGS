#if os(macOS)
import AppKit
import SwiftUI

extension View {
    func trackpadTwoFingerScroll(_ action: @escaping @MainActor (CGSize) -> Void) -> some View {
        modifier(TrackpadTwoFingerScrollModifier(action: action))
    }
}

@MainActor private struct TrackpadTwoFingerScrollModifier: ViewModifier {
    let action: @MainActor (CGSize) -> Void

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { proxy in
                TrackpadScrollMonitor(action: action)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .allowsHitTesting(false)
            }
        }
    }
}

@MainActor private struct TrackpadScrollMonitor: NSViewRepresentable {
    let action: @MainActor (CGSize) -> Void

    func makeNSView(context: Context) -> MonitorView {
        let view = MonitorView()
        view.action = action
        return view
    }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.action = action
    }

    static func dismantleNSView(_ view: MonitorView, coordinator: Void) {
        view.stopMonitoring()
    }

    @MainActor final class MonitorView: NSView {
        var action: (@Sendable @MainActor (CGSize) -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()

            if window == nil {
                stopMonitoring()
            } else {
                startMonitoring()
            }
        }

        func stopMonitoring() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        private func startMonitoring() {
            guard monitor == nil else { return }

            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self,
                      let window = self.window,
                      event.window === window,
                      event.hasPreciseScrollingDeltas else { return event }

                let point = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(point) else { return event }

                self.action?(CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
                return nil
            }
        }
    }
}
#endif
