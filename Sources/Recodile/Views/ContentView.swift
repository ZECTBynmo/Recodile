import SwiftUI
import AVKit
import RecodileCore

let recorderAccent = Color(nsColor: NSColor(name: nil) { appearance in
    if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
        return NSColor(srgbRed: 0.34, green: 0.73, blue: 0.57, alpha: 1)
    }
    return NSColor(srgbRed: 0.06, green: 0.40, blue: 0.28, alpha: 1)
})

struct ContentView: View {
    @ObservedObject var model: AppModel
    @State private var inspectorVisible = true
    @State private var inspectorTab = "Clip"
    @State private var timelineFraction = 0.52
    @State private var resizeStart: Double?
    private var isEditor: Bool { model.phase == .preview || model.phase == .exporting }

    var body: some View {
        Group {
            if isEditor { editorLayout }
            else { CaptureSetupView(model: model) }
        }
        .frame(minWidth: isEditor ? 1000 : 820, minHeight: isEditor ? 720 : 560)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(recorderAccent)
        .toolbar { windowToolbar }
        .overlay { operationOverlay }
        .task(id: model.showsCapturePreview) { await model.runCapturePreview() }
        .task(id: "\(model.showsCapturePreview)-\(model.options.microphoneID)") { await model.runMicrophoneMeter() }
        .alert("Something needs attention", isPresented: Binding(
            get: { model.errorMessage != nil && !model.isCompact }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
    }

    private var editorLayout: some View {
        GeometryReader { geometry in
            let timelineHeight = min(max(290, geometry.size.height * timelineFraction), geometry.size.height - 280)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    VStack(spacing: 12) {
                        HStack {
                            Text(model.recording?.title ?? "Recording").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Spacer()
                            Label(model.editorSaveMessage, systemImage: "checkmark.circle")
                                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        editorStage
                        PreviewTransportView(model: model)
                    }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
                    if inspectorVisible {
                        Divider()
                        VStack(spacing: 0) {
                            Picker("Inspector", selection: $inspectorTab) {
                                Text("Clip").tag("Clip")
                                Text("Video").tag("Video")
                            }.pickerStyle(.segmented).labelsHidden().padding(12)
                            Divider()
                            if inspectorTab == "Clip" {
                                if let clip = model.selectedClip, let track = model.selectedTrack {
                                    ClipInspector(model: model, clip: clip, track: track)
                                } else {
                                    VStack(alignment: .leading, spacing: 12) {
                                        Image(systemName: "cursorarrow.click").font(.title2).foregroundStyle(.secondary)
                                        Text("Select a clip").font(.headline)
                                        Text("Click a video or audio clip to adjust timing, volume, and fades.").font(.callout).foregroundStyle(.secondary)
                                        Spacer()
                                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                                }
                            } else {
                                ScrollView { VStack(alignment: .leading, spacing: 16) { editorOptions }.padding(16) }
                            }
                        }.frame(width: 252).background(Color(nsColor: .controlBackgroundColor))
                    }
                }.frame(maxHeight: .infinity)
                ZStack {
                    Color(nsColor: .separatorColor).opacity(0.35)
                    Capsule().fill(.secondary.opacity(0.5)).frame(width: 34, height: 3)
                }.frame(height: 9).contentShape(Rectangle())
                    .onHover { if $0 { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture().onChanged { value in
                        if resizeStart == nil { resizeStart = timelineHeight }
                        let height = min(geometry.size.height - 280, max(290, (resizeStart ?? timelineHeight) - value.translation.height))
                        timelineFraction = height / geometry.size.height
                    }.onEnded { _ in resizeStart = nil })
                    .accessibilityLabel("Resize timeline").accessibilityAdjustableAction {
                        timelineFraction = min(0.7, max(0.3, timelineFraction + ($0 == .increment ? 0.05 : -0.05)))
                    }.help("Drag to resize the timeline")
                if model.project != nil {
                    TimelineEditorView(model: model).frame(height: timelineHeight)
                } else {
                    ContentUnavailableView("No edit project", systemImage: "film.stack",
                        description: Text("Open a recording to start editing.")).frame(height: timelineHeight)
                }
            }
        }.onChange(of: model.selectedClipID) { _, id in if id != nil { inspectorTab = "Clip" } }
    }

    @ToolbarContentBuilder private var windowToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            HStack(spacing: 8) {
                BrandMark(size: 25)
                Text("Recodile").font(.system(size: 14, weight: .semibold))
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Recodile")
        }
        if #available(macOS 26.0, *) {
            ToolbarSpacer(.flexible, placement: .automatic)
        } else {
            ToolbarItem(placement: .principal) { Spacer() }
        }
        ToolbarItem(placement: .automatic) {
            HStack { recordingsMenu }.fixedSize()
        }
        ToolbarItem(placement: .automatic) {
            HStack {
                if isEditor {
                    Button { model.newRecording() } label: { Label("New Recording", systemImage: "plus") }
                        .disabled(model.phase == .exporting)
                    Button { inspectorVisible.toggle() } label: { Image(systemName: "sidebar.right") }
                        .help(inspectorVisible ? "Hide inspector" : "Show inspector").accessibilityLabel("Toggle inspector")
                } else {
                    Button { model.toggleRecorderMode() } label: {
                        Label("Compact", systemImage: "rectangle.compress.vertical")
                    }
                    .help("Use compact recorder (⇧⌘M)")
                    .disabled(model.phase != .setup)
                }
            }
            .labelStyle(.titleAndIcon).buttonStyle(.borderless).controlSize(.large).fixedSize()
        }
        ToolbarItem(placement: .automatic) {
            HStack {
                if isEditor {
                    Button { Task { await model.exportRecording() } } label: {
                        Label("Export…", systemImage: "square.and.arrow.up").fontWeight(.semibold)
                    }
                    .buttonStyle(RecorderPrimaryButtonStyle())
                    .disabled(model.phase != .preview || model.preparingPreview || model.isImportingAudio || model.player == nil)
                } else {
                    Button { model.beginRecording() } label: {
                        Label("Record", systemImage: "record.circle").fontWeight(.semibold)
                            .padding(.horizontal, 8)
                    }
                    .buttonStyle(RecorderPrimaryButtonStyle())
                    .disabled(!model.canRecord)
                    .accessibilityLabel("Start recording")
                    .help(model.canRecord ? "Start recording (⇧⌘R)" : "Choose an available capture source and check device access")
                }
            }
            .labelStyle(.titleAndIcon).controlSize(.large).fixedSize()
        }
    }

    private var recordingsMenu: some View {
        Menu {
            Button("Open Video…") { Task { await model.importRecording() } }
            if !model.recentRecordings.isEmpty {
                Divider()
                ForEach(model.recentRecordings.prefix(12)) { take in
                    Button("\(take.title) · \(take.createdAt.formatted(date: .abbreviated, time: .shortened))") {
                        Task { await model.openRecording(take) }
                    }
                }
            }
        } label: { Text("Recordings") }
        .menuStyle(.button).buttonStyle(.borderless).tint(.primary)
        .accessibilityLabel("Recordings")
        .disabled(model.isCapturing || model.phase == .exporting)
    }

    private var editorStage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color.black)
            if let player = model.player { NativePlayer(player: player).clipShape(RoundedRectangle(cornerRadius: 14)) }
            if model.preparingPreview { ProgressView().tint(.white).padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12)) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Recording preview")
    }

    private var editorOptions: some View {
        Group {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("Recording")
                Text(model.recording?.title ?? "Recording").font(.system(size: 14, weight: .medium)).lineLimit(2)
                if let recording = model.recording {
                    Text("\(recording.width) × \(recording.height) · \(recording.frameRate) fps")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(recording.createdAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("Appearance")
                Text("Background").font(.system(size: 12))
                HStack(spacing: 12) {
                    ForEach(Backdrop.allCases) { backdrop in
                        Button {
                            model.changeProject { $0.backdrop = backdrop }
                        } label: {
                            RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: backdrop.color))
                                .frame(width: 44, height: 34)
                                .overlay {
                                    if backdrop == .none { Image(systemName: "nosign").font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)) }
                                }
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(model.project?.backdrop == backdrop ? recorderAccent : .primary.opacity(0.12), lineWidth: model.project?.backdrop == backdrop ? 3 : 1))
                        }.buttonStyle(.plain).help(backdrop.rawValue).accessibilityLabel("\(backdrop.rawValue) background")
                    }
                }
                Text(model.project?.backdrop.rawValue ?? "None").font(.system(size: 11)).foregroundStyle(.secondary)
                if model.recording?.cameraURL != nil {
                    Toggle("Camera overlay", isOn: Binding(
                        get: { model.project?.showCamera ?? true },
                        set: { value in model.changeProject { $0.showCamera = value } }
                    )).toggleStyle(.switch).controlSize(.small)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("Export")
                HStack { Text("Format"); Spacer(); Text("MP4 / H.264").foregroundStyle(.secondary) }
                    .font(.system(size: 12))
                Picker("Resolution", selection: $model.exportSize) {
                    ForEach(ExportSize.allCases) { size in Text(size.rawValue).tag(size) }
                }.controlSize(.regular).font(.system(size: 13))
                if let url = model.exportedURL {
                    Label("Export complete", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.system(size: 12))
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(.link)
                } else {
                    Text("Your original recording stays untouched.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .disabled(model.phase == .exporting)
    }

    @ViewBuilder private var operationOverlay: some View {
        if [.countdown, .starting, .stopping, .exporting].contains(model.phase) {
            ZStack {
                Color.black.opacity(0.18).ignoresSafeArea()
                VStack(spacing: 18) {
                    if model.phase == .countdown {
                        Text("\(model.countdownRemaining)").font(.system(size: 76, weight: .semibold, design: .rounded)).contentTransition(.numericText())
                        Text("Get ready to record").font(.headline)
                        Button("Cancel") { model.cancelCountdown() }.keyboardShortcut(.cancelAction)
                    } else if model.phase == .exporting {
                        Text("Exporting your video").font(.headline)
                        ProgressView(value: model.exportProgress).frame(width: 220)
                        Text("\(Int(model.exportProgress * 100))%").monospacedDigit().foregroundStyle(.secondary)
                        Button("Cancel export") { model.cancelExport() }
                    } else {
                        ProgressView()
                        Text(model.phase == .stopping ? "Saving your recording…" : "Preparing to record…").font(.headline)
                    }
                }.padding(36).frame(minWidth: 240).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 13, weight: .semibold))
    }


}

/// Keep the main action prominent inside AppKit's toolbar hosting environment.
private struct RecorderPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.white : Color.secondary)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(isEnabled ? Color(red: 0.10, green: 0.42, blue: 0.30).opacity(configuration.isPressed ? 0.75 : 1) : Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(isEnabled ? 0.05 : 0.10)))
            .contentShape(Rectangle())
    }
}

private struct NativePlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.showsFullScreenToggleButton = false
        view.allowsVideoFrameAnalysis = false
        view.showsSharingServiceButton = false
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}

struct RecordingHUD: View {
    @ObservedObject var model: AppModel
    var body: some View {
        HStack(spacing: 14) {
            BrandMark(size: 25)
            Circle().fill(.red).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.phase == .stopping ? "Saving…" : "Recording").font(.system(size: 11)).foregroundStyle(.secondary)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(TimeLabel.string(context.date.timeIntervalSince(model.startedAt ?? context.date)))
                        .font(.system(size: 17, weight: .medium, design: .monospaced))
                }
            }
            Spacer()
            Button { Task { await model.stopRecording() } } label: {
                Label("Stop", systemImage: "stop.fill").font(.system(size: 12, weight: .semibold)).padding(.vertical, 5)
            }.buttonStyle(.borderedProminent).tint(recorderAccent)
                .disabled(model.phase != .recording).accessibilityLabel("Stop recording")
            Button { model.hideUI() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Hide controls — recording continues in the menu bar")
            .accessibilityLabel("Hide recording controls")
        }
        .padding(.horizontal, 18).frame(width: 320, height: 66)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15))
    }
}
