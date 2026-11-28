import SwiftUI
import AVKit
import ScreenCaptureKit
import UniformTypeIdentifiers
import RecodileCore

enum AppPhase { case setup, countdown, starting, recording, stopping, preview, exporting }

@MainActor
final class AppModel: ObservableObject {
    @Published var phase: AppPhase = .setup
    @Published var options = CaptureOptions()
    @Published var displays: [CaptureSource] = []
    @Published var windows: [CaptureSource] = []
    @Published var microphones: [AVCaptureDevice] = []
    @Published var cameras: [AVCaptureDevice] = []
    @Published var hasScreenPermission = CGPreflightScreenCaptureAccess()
    @Published var loadingSources = false
    @Published var thumbnail: NSImage?
    @Published private(set) var thumbnailError: String?
    @Published private(set) var sourceLoadError: String?
    @Published private(set) var refreshingThumbnail = false
    @Published private(set) var captureDimensions: CGSize?
    @Published private(set) var microphoneLevel: Float = 0
    @Published private(set) var microphoneMeterError: String?
    @Published private(set) var microphoneMeterActive = false
    @Published var countdownRemaining = 3
    @Published var startedAt: Date?
    @Published var recording: Recording?
    @Published var recentRecordings: [Recording] = []
    @Published var player: AVPlayer?
    @Published var edits = EditSettings(duration: 0)
    @Published var exportSize: ExportSize = .original
    @Published var exportProgress: Double = 0
    @Published var exportedURL: URL?
    @Published var preparingPreview = false
    @Published var errorMessage: String?
    @Published private(set) var isCompact = false
    @Published private(set) var isUIHidden = false
    weak var mainWindow: NSWindow?

    private var ownApp: SCRunningApplication?
    private var store: RecordingStore?
    private var recorder: ScreenRecorder?
    private var pendingRecording: Recording?
    private var prepared: PreparedVideo?
    private var countdownTask: Task<Void, Never>?
    private var thumbnailRevision = UUID()
    private var microphoneRevision = UUID()
    private let microphoneMonitor = MicrophoneMonitor()
    private var previewRevision = UUID()
    private let regionSelector = RegionSelector()
    private let exporter = VideoExporter()
    private var hud: NSPanel?
    private var compactPanel: NSPanel?
    private var windowVisibilityDelegate: WindowVisibilityDelegate?
    private let compactPreferenceKey = "compactRecorder"

    var availableSources: [CaptureSource] { options.kind == .window ? windows : displays }
    var selectedSource: CaptureSource? { availableSources.first { $0.id == options.sourceID } }
    var canRecord: Bool {
        phase == .setup && hasScreenPermission && sourceLoadError == nil && selectedSource != nil && captureDeviceIssue == nil &&
        (options.kind != .area || options.region != nil)
    }
    var isCapturing: Bool { [.countdown, .starting, .recording, .stopping].contains(phase) }
    var showsCapturePreview: Bool { phase == .setup && !isCompact && !isUIHidden }
    var needsDevicePermission: Bool {
        (options.microphoneID != "off" && [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))) ||
        (options.cameraID != "off" && [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)))
    }
    var captureDeviceIssue: String? {
        if options.microphoneID != "off" {
            if !microphones.contains(where: { $0.uniqueID == options.microphoneID }) { return "The selected microphone is disconnected." }
            if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio)) { return "Microphone access is required for the selected input." }
        }
        if options.cameraID != "off" {
            if !cameras.contains(where: { $0.uniqueID == options.cameraID }) { return "The selected camera is disconnected." }
            if [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) { return "Camera access is required for the selected device." }
        }
        return nil
    }

    init() {
        do { store = try RecordingStore(); recentRecordings = try store?.load() ?? [] }
        catch { errorMessage = error.localizedDescription }
    }

    func refreshSources(requestPermission: Bool = false) async {
        guard phase == .setup, !loadingSources else { return }
        loadingSources = true
        defer { loadingSources = false }
        if requestPermission && !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
        hasScreenPermission = CGPreflightScreenCaptureAccess()
        microphones = CaptureCatalog.microphones
        cameras = CaptureCatalog.cameras
        guard hasScreenPermission else {
            invalidateThumbnail()
            displays = []; windows = []
            return
        }
        do {
            let result = try await CaptureCatalog.sources()
            displays = result.displays
            windows = result.windows
            ownApp = result.ownApp
            sourceLoadError = nil
            // Never silently switch to a different source when the selected one
            // disappears. The user must explicitly choose what will be recorded.
            if options.sourceID == nil && options.kind != .window {
                options.sourceID = availableSources.first?.id
                options.region = nil
            }
            await refreshThumbnail()
        } catch {
            sourceLoadError = error.localizedDescription
            invalidateThumbnail()
        }
    }

    func selectCaptureKind(_ kind: CaptureKind) {
        guard options.kind != kind else { return }
        options.kind = kind
        options.sourceID = kind == .window ? nil : availableSources.first?.id
        options.region = nil
        invalidateThumbnail()
        Task { await refreshThumbnail() }
    }

    func selectCaptureSource(_ sourceID: String?, kind: CaptureKind? = nil) {
        if let kind { options.kind = kind }
        options.sourceID = sourceID
        options.region = nil
        invalidateThumbnail()
        Task { await refreshThumbnail() }
    }

    private func invalidateThumbnail() {
        thumbnailRevision = UUID()
        thumbnail = nil
        thumbnailError = nil
        captureDimensions = nil
        refreshingThumbnail = false
    }

    func refreshThumbnail() async {
        let revision = UUID()
        thumbnailRevision = revision
        guard showsCapturePreview, let source = selectedSource, hasScreenPermission,
              sourceLoadError == nil, options.kind != .area || options.region != nil else {
            invalidateThumbnail()
            return
        }
        refreshingThumbnail = true
        defer { if thumbnailRevision == revision { refreshingThumbnail = false } }
        do {
            let filter = try CaptureCatalog.filter(for: source, ownApp: ownApp)
            let configuration = CaptureCatalog.configuration(filter: filter, options: options)
            let dimensions = CGSize(width: configuration.width, height: configuration.height)
            let size = CaptureGeometry.pixelSize(points: CGSize(width: configuration.width, height: configuration.height), scale: 1, maximumDimension: 2048)
            configuration.width = Int(size.width)
            configuration.height = Int(size.height)
            configuration.capturesAudio = false
            configuration.captureMicrophone = false
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            guard thumbnailRevision == revision, showsCapturePreview, !Task.isCancelled else { return }
            thumbnail = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
            captureDimensions = dimensions
            thumbnailError = nil
        } catch {
            guard thumbnailRevision == revision, !Task.isCancelled else { return }
            let firstFailure = thumbnailError == nil
            thumbnail = nil
            thumbnailError = error.localizedDescription
            // Distinguish a preview-only failure from a source that disappeared.
            // Only remove the unavailable source; don't replace the user's choice
            // or rebuild the whole menu while they're interacting with it.
            if firstFailure {
                do {
                    let catalog = try await CaptureCatalog.sources()
                    guard thumbnailRevision == revision, !Task.isCancelled else { return }
                    let sources = source.window == nil ? catalog.displays : catalog.windows
                    if !sources.contains(where: { $0.id == source.id }) {
                        displays.removeAll { $0.id == source.id }
                        windows.removeAll { $0.id == source.id }
                        invalidateThumbnail()
                    }
                } catch {
                    if thumbnailRevision == revision { sourceLoadError = error.localizedDescription }
                }
            }
        }
    }

    func runCapturePreview() async {
        guard showsCapturePreview else { invalidateThumbnail(); return }
        // Refresh the catalog on entry/activation or explicit request, rather
        // than changing menu choices beneath the pointer during selection.
        await refreshSources()
        while !Task.isCancelled && showsCapturePreview {
            await refreshThumbnail()
            do { try await Task.sleep(for: .seconds(thumbnailError == nil ? 1 : 3)) } catch { return }
        }
    }

    func runMicrophoneMeter() async {
        let revision = UUID()
        microphoneRevision = revision
        microphoneLevel = 0
        microphoneMeterActive = false
        microphoneMeterError = nil
        await microphoneMonitor.stop()
        guard showsCapturePreview, options.microphoneID != "off", !Task.isCancelled else { return }
        let deviceID = options.microphoneID
        do {
            try await CaptureCatalog.authorize(.audio)
            try Task.checkCancellation()
            try await microphoneMonitor.start(deviceID: deviceID) { [weak self] level in
                Task { @MainActor in
                    guard let self, self.microphoneRevision == revision else { return }
                    self.microphoneLevel = level
                }
            }
            try Task.checkCancellation()
            guard microphoneRevision == revision else { return }
            microphoneMeterActive = true
            while !Task.isCancelled { try await Task.sleep(for: .seconds(1)) }
        } catch is CancellationError {
        } catch {
            if microphoneRevision == revision { microphoneMeterError = error.localizedDescription }
        }
        if microphoneRevision == revision {
            microphoneMeterActive = false
            microphoneLevel = 0
            await microphoneMonitor.stop()
        }
    }

    func selectRegion() async {
        guard let display = selectedSource?.display else { return }
        mainWindow?.orderOut(nil)
        compactPanel?.orderOut(nil)
        let region = await regionSelector.select(on: display.displayID)
        showRecorder()
        if let region { options.region = region }
        await refreshThumbnail()
    }

    func beginRecording() {
        guard canRecord else { return }
        showRecorder()
        phase = .starting
        exportedURL = nil
        countdownTask = Task { [self] in
            do {
                microphoneRevision = UUID()
                microphoneMeterActive = false
                microphoneLevel = 0
                await microphoneMonitor.stop()
                if options.microphoneID != "off" { try await CaptureCatalog.authorize(.audio) }
                if options.cameraID != "off" { try await CaptureCatalog.authorize(.video) }
                // Re-fetch the selected source, so a disconnected display or closed window
                // fails explicitly rather than silently recording something else.
                let catalog = try await CaptureCatalog.sources()
                let sources = options.kind == .window ? catalog.windows : catalog.displays
                guard let source = sources.first(where: { $0.id == options.sourceID }) else {
                    throw MediaError.captureFailed("The selected source is no longer available. Refresh the list and choose another source.")
                }
                let filter = try CaptureCatalog.filter(for: source, ownApp: catalog.ownApp)
                if options.countdown {
                    phase = .countdown
                    for value in (1...3).reversed() {
                        countdownRemaining = value
                        try await Task.sleep(for: .seconds(1))
                    }
                }
                try Task.checkCancellation()
                phase = .starting
                guard let store else { throw MediaError.captureFailed("The recordings folder is unavailable.") }
                let take = try store.create(title: source.name, frameRate: options.frameRate)
                pendingRecording = take
                let recorder = ScreenRecorder()
                self.recorder = recorder
                recorder.onUnexpectedStop = { [weak self] error in
                    guard let self, self.phase == .recording else { return }
                    Task {
                        await self.stopRecording()
                        self.errorMessage = "Recording was interrupted: \(error.localizedDescription)"
                    }
                }
                player?.pause()
                mainWindow?.orderOut(nil)
                compactPanel?.orderOut(nil)
                try await recorder.start(filter: filter, options: options, recording: take)
                startedAt = Date()
                phase = .recording
                showRecordingHUD()
            } catch is CancellationError {
                phase = .setup
                showRecorder()
            } catch {
                phase = .setup
                errorMessage = error.localizedDescription
                showRecorder()
            }
            countdownTask = nil
        }
    }

    func cancelCountdown() {
        guard phase == .countdown else { return }
        countdownTask?.cancel()
    }

    func stopRecording() async {
        guard phase == .recording, let recorder, var take = pendingRecording else { return }
        phase = .stopping
        do {
            let result = try await recorder.stop()
            take.cameraOffset = result.cameraOffset
            let asset = AVURLAsset(url: take.screenURL)
            take.duration = try await asset.load(.duration).seconds
            guard take.duration.isFinite, take.duration >= 0.1,
                  let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.missingFrames }
            let size = try await track.load(.naturalSize)
            take.width = Int(size.width)
            take.height = Int(size.height)
            try store?.save(take)
            recentRecordings = try store?.load() ?? []
            await openRecording(take)
            if let warning = result.cameraWarning { errorMessage = warning }
        } catch {
            phase = .setup
            errorMessage = error.localizedDescription
        }
        self.recorder = nil
        pendingRecording = nil
        startedAt = nil
        hud?.orderOut(nil)
        hud = nil
        if phase == .setup { showRecorder() }
        else { showMainWindow() }
    }

    func openRecording(_ take: Recording) async {
        guard ![.recording, .countdown, .starting, .exporting].contains(phase) else { return }
        player?.pause()
        recording = take
        edits = EditSettings(duration: take.duration)
        exportedURL = nil
        phase = .preview
        showMainWindow()
        await rebuildPreview()
    }

    func rebuildPreview() async {
        guard let recording, phase == .preview else { return }
        let revision = UUID()
        previewRevision = revision
        preparingPreview = true
        let position = player?.currentTime().seconds ?? 0
        player?.pause()
        do {
            let video = try await VideoEditor.prepare(recording: recording, settings: edits)
            guard previewRevision == revision else { return }
            prepared = video
            let item = video.playerItem()
            item.forwardPlaybackEndTime = CMTime(seconds: edits.trimEnd, preferredTimescale: 600)
            let player = AVPlayer(playerItem: item)
            await player.seek(to: CMTime(seconds: max(edits.trimStart, min(position, edits.trimEnd)), preferredTimescale: 600))
            guard previewRevision == revision else { return }
            self.player = player
        } catch {
            guard previewRevision == revision else { return }
            prepared = nil
            player = nil
            errorMessage = error.localizedDescription
        }
        if previewRevision == revision { preparingPreview = false }
    }

    func updateTrim() {
        guard let player else { return }
        exportedURL = nil
        player.currentItem?.forwardPlaybackEndTime = CMTime(seconds: edits.trimEnd, preferredTimescale: 600)
        player.currentItem?.reversePlaybackEndTime = CMTime(seconds: edits.trimStart, preferredTimescale: 600)
        let time = player.currentTime().seconds
        if time < edits.trimStart || time >= edits.trimEnd {
            player.seek(to: CMTime(seconds: edits.trimStart, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func newRecording() {
        guard phase == .preview else { return }
        previewRevision = UUID()
        preparingPreview = false
        player?.pause()
        player = nil
        prepared = nil
        recording = nil
        phase = .setup
        showRecorder()
        Task { await refreshSources() }
    }

    func exportRecording() async {
        guard phase == .preview, !preparingPreview, let recording, let prepared else { return }
        showMainWindow()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        panel.nameFieldStringValue = "Recodile \(formatter.string(from: recording.createdAt)).mp4"
        panel.canCreateDirectories = true
        panel.title = "Export recording"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let sourcePaths = [recording.screenURL, recording.cameraURL].compactMap { $0 }
            .map { $0.resolvingSymlinksInPath().standardizedFileURL }
        guard !sourcePaths.contains(destination.resolvingSymlinksInPath().standardizedFileURL) else {
            errorMessage = "Choose a different filename to preserve your original recording."
            return
        }
        player?.pause()
        phase = .exporting
        exportProgress = 0
        exportedURL = nil
        let progressTask = Task {
            while !Task.isCancelled {
                exportProgress = Double(exporter.progress)
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        defer { progressTask.cancel(); phase = .preview }
        do {
            try await exporter.export(prepared, settings: edits, size: exportSize, to: destination)
            exportProgress = 1
            exportedURL = destination
        } catch {
            if (error as NSError).code != NSUserCancelledError && (error as NSError).code != AVError.operationCancelled.rawValue {
                errorMessage = error.localizedDescription
            }
        }
    }

    func cancelExport() { exporter.cancel() }

    func importRecording() async {
        guard phase == .setup || phase == .preview else { return }
        revealUI()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let store else { return }
        do {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0, let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
            let size = try await track.load(.naturalSize)
            let rate = try await track.load(.nominalFrameRate)
            var take = try store.create(title: url.deletingPathExtension().lastPathComponent, frameRate: rate > 45 ? 60 : 30)
            try FileManager.default.copyItem(at: url, to: take.screenURL)
            take.duration = duration
            take.width = Int(size.width)
            take.height = Int(size.height)
            try store.save(take)
            recentRecordings = try store.load()
            await openRecording(take)
        } catch { errorMessage = error.localizedDescription }
    }

    func attachMainWindow(_ window: NSWindow) {
        mainWindow = window
        if window.delegate !== windowVisibilityDelegate {
            let visibilityDelegate = WindowVisibilityDelegate(original: window.delegate) { [weak self] in
                self?.hideUI()
            }
            windowVisibilityDelegate = visibilityDelegate
            window.delegate = visibilityDelegate
        }
        if phase == .setup && UserDefaults.standard.bool(forKey: compactPreferenceKey) {
            showCompactRecorder()
        }
    }

    func showRecorder() {
        if phase == .setup && UserDefaults.standard.bool(forKey: compactPreferenceKey) {
            showCompactRecorder()
        } else {
            showMainWindow()
        }
    }

    func toggleRecorderMode() {
        guard phase == .setup else { return }
        if isCompact {
            useFullRecorder()
        } else {
            showCompactRecorder()
        }
    }

    func useFullRecorder() {
        guard phase == .setup else { return }
        UserDefaults.standard.set(false, forKey: compactPreferenceKey)
        showMainWindow()
        Task { await refreshThumbnail() }
    }

    func hideUI() {
        player?.pause()
        mainWindow?.orderOut(nil)
        compactPanel?.orderOut(nil)
        hud?.orderOut(nil)
        isUIHidden = true
    }

    func noteApplicationHidden() {
        player?.pause()
        isUIHidden = true
    }

    func revealUI() {
        switch phase {
        case .recording, .stopping:
            showRecordingHUD()
        case .setup:
            showRecorder()
        case .countdown, .starting:
            if isCompact, let compactPanel {
                isUIHidden = false
                NSApp.unhide(nil)
                compactPanel.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            } else { showMainWindow() }
        case .preview, .exporting:
            showMainWindow()
        }
    }

    func showCompactRecorder() {
        guard phase == .setup else { return }
        isUIHidden = false
        NSApp.unhide(nil)
        UserDefaults.standard.set(true, forKey: compactPreferenceKey)
        isCompact = true
        // Invalidate any screenshot already in flight when collapsing the full window.
        thumbnailRevision = UUID()
        thumbnail = nil
        if compactPanel == nil {
            let panel = CompactRecorderPanel(contentRect: NSRect(x: 0, y: 0, width: 752, height: 64),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.title = "Recodile — Compact recorder"
            panel.identifier = NSUserInterfaceItemIdentifier("compact-recorder")
            panel.level = .floating
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isMovableByWindowBackground = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.appearance = mainWindow?.effectiveAppearance
            panel.contentView = NSHostingView(rootView: CompactRecorderView(model: self))
            if let screen = mainWindow?.screen ?? NSScreen.main {
                panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 376, y: screen.visibleFrame.minY + 36))
            }
            compactPanel = panel
        }
        mainWindow?.orderOut(nil)
        compactPanel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showMainWindow() {
        isUIHidden = false
        NSApp.unhide(nil)
        isCompact = false
        compactPanel?.orderOut(nil)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func openDevicePrivacySettings() {
        let microphoneNeedsAccess = options.microphoneID != "off" && AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
        let pane = microphoneNeedsAccess ? "Privacy_Microphone" : "Privacy_Camera"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func showRecordingHUD() {
        isUIHidden = false
        NSApp.unhide(nil)
        if let hud { hud.orderFrontRegardless(); return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 320, height: 66),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: RecordingHUD(model: self))
        if let screen = NSScreen.main {
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 160, y: screen.visibleFrame.minY + 28))
        }
        hud = panel
        panel.orderFrontRegardless()
    }
}
