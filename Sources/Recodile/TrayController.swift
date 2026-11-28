import AppKit
import Combine
import SwiftUI

/// Owned by the app delegate, independently of any open recorder/editor windows.
@MainActor
final class TrayController {
    private let model: AppModel
    private let item: NSStatusItem
    private var changes: AnyCancellable?
    private var appearanceObservation: NSKeyValueObservation?
    private var highlightObservation: NSKeyValueObservation?
    private var displayedRecordingState: Bool?

    init(model: AppModel) {
        self.model = model
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "RecodileMenuBarItem"
        item.menu = NSHostingMenu(rootView: TrayMenu(model: model))
        item.button?.setAccessibilityLabel("Recodile")
        appearanceObservation = item.button?.observe(\.effectiveAppearance) { [weak self] _, _ in
            Task { @MainActor in self?.updateStatus(forceImageRefresh: true) }
        }
        highlightObservation = item.button?.observe(\.isHighlighted) { [weak self] _, _ in
            Task { @MainActor in self?.updateStatus(forceImageRefresh: true) }
        }
        updateStatus()
        changes = model.objectWillChange.sink { [weak self] in
            // Published values change immediately after objectWillChange is sent.
            Task { @MainActor in self?.updateStatus() }
        }
    }

    func openMenu() {
        // Offer the same actions by keyboard, even when the system menu bar is
        // hidden. Let the originating application menu finish tracking first.
        DispatchQueue.main.async { [weak self] in
            guard let menu = self?.item.menu else { return }
            let anchor = (NSApp.keyWindow ?? NSApp.orderedWindows.first { $0.isVisible && $0.canBecomeMain })?.contentView
            let point = anchor.map { NSPoint(x: $0.bounds.maxX - 24, y: $0.bounds.maxY - 24) } ?? NSEvent.mouseLocation
            menu.popUp(positioning: nil, at: point, in: anchor)
        }
    }

    private func updateStatus(forceImageRefresh: Bool = false) {
        let recording = model.phase == .recording
        if let button = item.button, forceImageRefresh || displayedRecordingState != recording {
            button.image = BrandAssets.menuBarIcon(recording: recording, highlighted: button.isHighlighted,
                                                  appearance: button.effectiveAppearance)
            displayedRecordingState = recording
        }
        item.button?.toolTip = recording ? "Recodile — Recording" : "Recodile"
        item.button?.setAccessibilityHelp(recording ? "Recording in progress" : "Recording controls and windows")
    }
}
