import AppKit
import RecodileCore

@MainActor
final class RegionSelector {
    private var panel: NSPanel?
    private var continuation: CheckedContinuation<CGRect?, Never>?

    func select(on displayID: CGDirectDisplayID) async -> CGRect? {
        guard let screen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        }) else { return nil }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            let panel = SelectionPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.onFinish = { [weak self] selection in
                let result = selection.map { CaptureGeometry.captureRect(selection: $0, displaySize: screen.frame.size) }
                self?.panel?.orderOut(nil)
                self?.panel = nil
                self?.continuation?.resume(returning: result)
                self?.continuation = nil
            }
            panel.contentView = view
            self.panel = panel
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
            NSCursor.crosshair.push()
        }
    }
}

private final class SelectionPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SelectionView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var start: NSPoint?
    private var selection: CGRect?
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
        selection = nil
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(point.x - start.x), height: abs(point.y - start.y)).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let selection, selection.width >= 32, selection.height >= 32 else { return }
        NSCursor.pop()
        onFinish?(selection)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { NSCursor.pop(); onFinish?(nil) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.40).setFill()
        bounds.fill()
        if let selection {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            selection.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.setStroke()
            let path = NSBezierPath(rect: selection.insetBy(dx: -1, dy: -1))
            path.lineWidth = 2
            path.stroke()
            drawLabel("\(Int(selection.width)) × \(Int(selection.height))", at: NSPoint(x: selection.minX + 8, y: selection.maxY + 10))
        }
        drawLabel("Drag to select an area · Esc to cancel", at: NSPoint(x: bounds.midX - 150, y: bounds.maxY - 70))
    }
    private func drawLabel(_ text: String, at point: NSPoint) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium), .foregroundColor: NSColor.white,
            .backgroundColor: NSColor.black.withAlphaComponent(0.75)
        ])
    }
}
