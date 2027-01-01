import AppKit
import SwiftUI

/// Hides the main window instead of closing it, so it comes back as it was.
/// Closing and reopening a SwiftUI Window has crashed AppKit on macOS 26.
enum MainWindow {
    private static var keeper: Keeper?

    static func find() -> NSWindow? { keeper?.window }

    static func show() {
        NSApp.activate()
        find()?.makeKeyAndOrderFront(nil)
    }

    fileprivate static func adopt(_ window: NSWindow) {
        guard keeper?.window !== window else { return }
        keeper = Keeper(window)
    }

    /// Sits in front of SwiftUI's own window delegate and passes everything on
    /// but the question whether the window may close.
    private final class Keeper: NSObject, NSWindowDelegate {
        private(set) weak var window: NSWindow?
        private nonisolated(unsafe) weak var original: (any NSWindowDelegate)?  // Set once, before any message arrives.

        init(_ window: NSWindow) {
            self.window = window
            original = window.delegate
            super.init()
            window.delegate = self
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            sender.orderOut(nil)
            return false
        }

        nonisolated override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector) || original?.responds(to: selector) == true
        }

        nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
            original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
        }
    }
}

extension View {
    /// Marks the window this view is in as the main window.
    func isMainWindow() -> some View { background(Finder()) }
}

private struct Finder: NSViewRepresentable {
    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // SwiftUI sets its own delegate around this moment; go after it.
            DispatchQueue.main.async { [weak self] in if let window = self?.window { MainWindow.adopt(window) } }
        }
    }

    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) {}
}
