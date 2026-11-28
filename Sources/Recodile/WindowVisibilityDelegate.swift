import AppKit

/// Closing the main window hides it so its preview/edit state remains available.
/// Forward all other delegate callbacks to SwiftUI's original window delegate.
@MainActor
final class WindowVisibilityDelegate: NSObject, NSWindowDelegate {
    private let original: NSWindowDelegate?
    private let onClose: () -> Void

    init(original: NSWindowDelegate?, onClose: @escaping () -> Void) {
        self.original = original
        self.onClose = onClose
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Hide after AppKit finishes processing the close request; otherwise
        // cancelling that request can bring the window straight back to front.
        DispatchQueue.main.async { [onClose] in onClose() }
        return false
    }

    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (original?.responds(to: selector) ?? false)
    }

    override func forwardingTarget(for selector: Selector!) -> Any? {
        if let original, original.responds(to: selector) { return original }
        return super.forwardingTarget(for: selector)
    }
}
