import SwiftUI
import AppKit
import RecodileCore

extension AppModel {
    var viewport: TimelineViewport { TimelineViewport(duration: max(timelineExtent, project?.duration ?? 1), zoom: timelineZoom, start: timelineStart) }
    var canNavigateTimeline: Bool { phase == .preview && project != nil }
    var canSplitSelected: Bool {
        guard canEdit, let selectedClip else { return false }
        return snapped(playhead) > selectedClip.start + 0.001 && snapped(playhead) < selectedClip.end - 0.001
    }
    func applyViewport(_ viewport: TimelineViewport) {
        timelineZoom = viewport.zoom; timelineStart = viewport.start
    }
    func zoomTimeline(to zoom: Double, anchor: Double? = nil) {
        let view = viewport
        let focus = anchor ?? ((view.start...view.end).contains(playhead) ? playhead : (view.start + view.end) / 2)
        applyViewport(view.zoomed(to: zoom, anchor: focus))
    }
    func panTimeline(to start: Double) {
        if isPlaying { timelineFollowsPlayhead = false }
        applyViewport(viewport.panned(to: start))
    }
    func fitTimeline() { timelineExtent = project?.duration ?? 1; applyViewport(TimelineViewport(duration: timelineExtent)) }
    func zoomToSelectedClip() {
        guard let clip = selectedClip else { return }
        let duration = viewport.duration
        let view = TimelineViewport(duration: duration, zoom: duration / max(0.25, clip.duration * 1.2))
        applyViewport(view.centered(on: clip.start + clip.duration / 2))
    }
    func revealPlayhead(center: Bool = true) {
        let view = viewport
        if center { applyViewport(view.centered(on: playhead)) }
        else if playhead < view.start || playhead >= view.end {
            applyViewport(view.panned(to: playhead - view.visibleDuration * 0.1))
        }
    }
    func stepFrames(_ frames: Int) {
        seek(to: snapped(playhead) + Double(frames) / Double(max(1, recording?.frameRate ?? 30)))
        revealPlayhead(center: false)
    }
    func seekAndReveal(_ seconds: Double) { seek(to: seconds); revealPlayhead(center: false) }
    func setPreviewMuted(_ muted: Bool) { previewMuted = muted; player?.isMuted = muted }
    func setPlaybackSpeed(_ speed: Float) {
        playbackSpeed = speed
        if isPlaying { player?.rate = speed }
    }
}

/// Horizontal wheel/trackpad gestures pan the time viewport; vertical scrolling keeps working for tracks.
/// This transparent event observer doesn't intercept clip clicks or native text editing.
struct TimelineInput: NSViewRepresentable {
    let model: AppModel
    let width: Double
    func makeNSView(context: Context) -> InputView { InputView(model: model, width: width) }
    func updateNSView(_ view: InputView, context: Context) { view.timelineWidth = width }
    static func dismantleNSView(_ view: InputView, coordinator: ()) { view.stopObserving() }

    final class InputView: NSView {
        weak var model: AppModel?
        var timelineWidth: Double
        private var monitor: Any?
        init(model: AppModel, width: Double) {
            self.model = model; self.timelineWidth = width
            super.init(frame: .zero)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify, .keyDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        func stopObserving() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let model, let window,
                  event.window === window || (event.window == nil && window.isKeyWindow), model.canNavigateTimeline else { return event }
            if event.type == .keyDown {
                guard !(window.firstResponder is NSTextView),
                      event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return event }
                switch event.keyCode {
                case 123: model.stepFrames(event.modifierFlags.contains(.shift) ? -(model.recording?.frameRate ?? 30) : -1)
                case 124: model.stepFrames(event.modifierFlags.contains(.shift) ? (model.recording?.frameRate ?? 30) : 1)
                case 115: model.seekAndReveal(0)
                case 119: model.seekAndReveal(model.project?.duration ?? 0)
                case 51, 117: if model.selectedClip != nil { model.deleteClip() } else { return event }
                default:
                    switch event.charactersIgnoringModifiers?.lowercased() {
                    case "=", "+": model.zoomTimeline(to: model.timelineZoom * 1.5)
                    case "-": model.zoomTimeline(to: model.timelineZoom / 1.5)
                    case "h": model.timelinePanMode = true
                    case "v": model.timelinePanMode = false
                    default: return event
                    }
                }
                return nil
            }
            let point = convert(event.locationInWindow, from: nil)
            guard bounds.contains(point) else { return event }
            let view = model.viewport
            if event.type == .magnify {
                model.zoomTimeline(to: view.zoom * (1 + event.magnification), anchor: view.time(at: point.x / max(1, timelineWidth)))
                return nil
            }
            if event.modifierFlags.contains(.option) {
                model.zoomTimeline(to: view.zoom * exp(event.scrollingDeltaY * 0.015), anchor: view.time(at: point.x / max(1, timelineWidth)))
                return nil
            }
            if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || event.modifierFlags.contains(.shift) {
                let delta = abs(event.scrollingDeltaX) > 0 ? event.scrollingDeltaX : event.scrollingDeltaY
                model.panTimeline(to: view.start - delta / max(1, timelineWidth) * view.visibleDuration)
                return nil
            }
            return event
        }
    }
}
