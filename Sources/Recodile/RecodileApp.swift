import SwiftUI
import RecodileCore

@main
struct RecodileApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Recodile", id: "main") {
            ContentView(model: model)
                .background(WindowReader {
                    // Connect app-level services before compact mode hides this window.
                    delegate.model = model
                    model.attachMainWindow($0)
                })
                .task { await model.refreshSources() }
        }
        .defaultSize(width: 980, height: 690)
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Edit") { model.undoEdit() }.keyboardShortcut("z").disabled(!model.canUndo)
                Button("Redo Edit") { model.redoEdit() }.keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.canRedo)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Recording") { model.newRecording() }
                    .keyboardShortcut("n").disabled(model.phase != .preview)
                Button("Open Video…") { Task { await model.importRecording() } }
                    .keyboardShortcut("o").disabled(model.isCapturing || model.phase == .exporting)
            }
            CommandGroup(after: .toolbar) {
                Button(model.isCompact ? "Show Full Recorder" : "Use Compact Recorder") {
                    model.toggleRecorderMode()
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(model.phase != .setup)
                Button("Open Menu Bar Menu") { delegate.openTrayMenu() }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
            }
            CommandMenu("Recording") {
                Button(model.phase == .recording ? "Stop Recording" : "Start Recording") {
                    if model.phase == .recording { Task { await model.stopRecording() } }
                    else { model.beginRecording() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.canRecord && model.phase != .recording)
                Button("Export…") { Task { await model.exportRecording() } }
                    .keyboardShortcut("e").disabled(model.phase != .preview)
            }
            CommandMenu("Timeline") {
                Button("Play / Pause") { model.togglePlayback() }.keyboardShortcut(.space, modifiers: []).disabled(model.phase != .preview || model.preparingPreview)
                Button("Split Selected Clip") { model.splitClip() }.keyboardShortcut("b").disabled(!model.canSplitSelected)
                Button("Split All Tracks") { model.splitClip(allTracks: true) }.keyboardShortcut("b", modifiers: [.command, .shift]).disabled(!model.canEdit)
                Button("Delete Selected Clip") { model.deleteClip() }.keyboardShortcut(.delete, modifiers: [.command]).disabled(!model.canEdit || model.selectedClip == nil)
                Divider()
                Button("Add Audio…") { Task { await model.importAudio() } }.keyboardShortcut("a", modifiers: [.command, .shift]).disabled(!model.canEdit)
                Divider()
                Button("Zoom In") { model.zoomTimeline(to: model.timelineZoom * 1.5) }.keyboardShortcut("=", modifiers: [.command]).disabled(!model.canNavigateTimeline)
                Button("Zoom Out") { model.zoomTimeline(to: model.timelineZoom / 1.5) }.keyboardShortcut("-", modifiers: [.command]).disabled(!model.canNavigateTimeline)
                Button("Fit Timeline") { model.fitTimeline() }.keyboardShortcut("0").disabled(!model.canNavigateTimeline)
                Button("Zoom to Selection") { model.zoomToSelectedClip() }.keyboardShortcut("2").disabled(model.selectedClip == nil)
                Button("Show Playhead") { model.revealPlayhead() }.keyboardShortcut("j").disabled(!model.canNavigateTimeline)
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel? {
        didSet {
            if let model, tray == nil { tray = TrayController(model: model) }
        }
    }
    private var tray: TrayController?
    func openTrayMenu() { tray?.openMenu() }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = BrandAssets.appIcon
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let model, model.phase == .setup else { return }
        Task { await model.refreshSources() }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationDidHide(_ notification: Notification) { model?.noteApplicationHidden() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.revealUI()
        return true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        if model.phase == .recording {
            let alert = NSAlert()
            alert.messageText = "Stop recording and quit?"
            alert.informativeText = "Your recording will be saved before Recodile quits."
            alert.addButton(withTitle: "Keep Recording")
            alert.addButton(withTitle: "Stop and Quit")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
            Task { await model.stopRecording(); sender.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        }
        if model.phase == .countdown { model.cancelCountdown(); return .terminateNow }
        if [.starting, .stopping, .exporting].contains(model.phase) {
            let alert = NSAlert()
            alert.messageText = "Recodile is finishing up"
            alert.informativeText = "Wait for the current operation to finish, or cancel the export before quitting."
            alert.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }
}

private struct WindowReader: NSViewRepresentable {
    var onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let window = view.window { onWindow(window) } }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
