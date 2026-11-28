import SwiftUI
import RecodileCore

struct TrayMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(status)
        Button(showTitle) { model.revealUI() }
        Button("Hide Windows") { model.hideUI() }.disabled(model.isUIHidden)
        Divider()

        if model.phase == .recording {
            Button("Stop Recording") { Task { await model.stopRecording() } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
        } else if model.phase == .countdown {
            Button("Cancel Countdown") { model.cancelCountdown() }
        } else if model.phase == .setup {
            Button("Start Recording") { model.beginRecording() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!model.canRecord)
            if !model.canRecord {
                Button(model.hasScreenPermission ? "Choose Capture Source…" : "Allow Screen Recording…") {
                    model.revealUI()
                }
            }
        } else if model.phase == .preview {
            Button("New Recording") { model.newRecording() }.keyboardShortcut("n")
            Button("Export Video…") { Task { await model.exportRecording() } }
                .disabled(model.preparingPreview || model.player == nil)
        } else if model.phase == .exporting {
            Button("Cancel Export") { model.cancelExport() }
        }

        if model.phase == .setup {
            Menu("Recorder Mode") {
                Button { model.useFullRecorder() } label: {
                    if !model.isCompact { Label("Full Window", systemImage: "checkmark") }
                    else { Text("Full Window") }
                }
                Button { model.showCompactRecorder() } label: {
                    if model.isCompact { Label("Compact Bar", systemImage: "checkmark") }
                    else { Text("Compact Bar") }
                }
            }
        }

        Divider()
        Menu("Recent Recordings") {
            if model.recentRecordings.isEmpty { Text("No recordings yet") }
            ForEach(model.recentRecordings.prefix(8)) { take in
                Button("\(take.title) · \(take.createdAt.formatted(date: .abbreviated, time: .shortened))") {
                    Task { await model.openRecording(take) }
                }
            }
        }.disabled(model.isCapturing || model.phase == .exporting)
        Button("Open Video…") { Task { await model.importRecording() } }
            .disabled(model.isCapturing || model.phase == .exporting)
        Divider()
        Button("Quit Recodile") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private var status: String {
        switch model.phase {
        case .setup: "Recodile · Ready to record"
        case .countdown: "Recording starts in \(model.countdownRemaining)…"
        case .starting: "Preparing to record…"
        case .recording: "Recodile · Recording"
        case .stopping: "Saving recording…"
        case .preview: "Recodile · Preview"
        case .exporting: "Exporting · \(Int(model.exportProgress * 100))%"
        }
    }

    private var showTitle: String {
        switch model.phase {
        case .recording, .stopping: "Show Recording Controls"
        case .preview: "Show Preview"
        case .exporting: "Show Export Progress"
        default: "Show Recorder"
        }
    }
}
