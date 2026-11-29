import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import RecodileCore

extension AppModel {
    var selectedClip: TimelineClip? { selectedClipID.flatMap { project?.clip($0) } }
    var selectedTrack: TimelineTrack? { project?.tracks.first { $0.id == selectedTrackID } }
    var canEdit: Bool { phase == .preview && project != nil && !isImportingAudio && !isImportingWallpaper }
    var canUndo: Bool { canEdit && appearanceAdjustmentOriginal == nil && !undoProjects.isEmpty }
    var canRedo: Bool { canEdit && appearanceAdjustmentOriginal == nil && !redoProjects.isEmpty }

    func openRecording(_ take: Recording) async {
        guard ![.recording, .countdown, .starting, .exporting].contains(phase) else { return }
        previewTask?.cancel(); waveformTask?.cancel(); detachPlayerObserver()
        player?.pause(); player = nil; prepared = nil; project = nil
        recording = take; exportedURL = nil; playhead = 0; isPlaying = false
        appearanceAdjustmentOriginal = nil
        undoProjects = []; redoProjects = []; waveformPeaks = [:]; waveformErrors = []
        timelineThumbnails.clear()
        phase = .preview; preparingPreview = true; showMainWindow()
        let revision = UUID(); previewRevision = revision
        do {
            let saved = try store?.loadProject(for: take)
            let loaded: TimelineProject
            if let saved { loaded = saved }
            else { loaded = try await TimelineMedia.initialProject(for: take) }
            guard previewRevision == revision, recording?.id == take.id else { return }
            project = loaded
            selectedTrackID = loaded.tracks.first?.id; selectedClipID = loaded.tracks.first?.clips.first?.id
            rangeStart = 0; rangeEnd = min(loaded.duration, 5); timelineZoom = 1; timelineStart = 0
            timelineExtent = loaded.duration
            timelinePanMode = false
            editorSaveMessage = saved == nil ? "Edits saved automatically" : "Saved edits restored"
            loadWaveforms()
            await rebuildPreview()
        } catch {
            guard previewRevision == revision else { return }
            preparingPreview = false
            errorMessage = "Couldn’t open this edit project: \(error.localizedDescription) Your original media and saved edits are unchanged."
        }
    }

    func rebuildPreview() async {
        guard let recording, let project, phase == .preview else { return }
        let revision = UUID(); previewRevision = revision
        preparingPreview = true; prepared = nil
        player?.pause(); isPlaying = false
        do {
            let video = try await TimelineComposer.prepare(recording: recording, project: project)
            guard previewRevision == revision, !Task.isCancelled else { return }
            let newPlayer = AVPlayer(playerItem: video.playerItem())
            newPlayer.isMuted = previewMuted
            let requestedPlayhead = playhead
            let position = previewPosition(playhead, duration: project.duration)
            await newPlayer.seek(to: CMTime(seconds: position, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero)
            guard previewRevision == revision, !Task.isCancelled else { return }
            detachPlayerObserver()
            prepared = video; player = newPlayer; observedPlayer = newPlayer
            if abs(playhead - requestedPlayhead) > 0.0001 {
                newPlayer.seek(to: CMTime(seconds: previewPosition(playhead, duration: project.duration), preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: { _ in })
            }
            playerObserver = newPlayer.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self, weak newPlayer] time in
                Task { @MainActor in
                    guard let self, let newPlayer, self.player === newPlayer else { return }
                    if time.seconds.isFinite, self.isPlaying || newPlayer.rate != 0 {
                        self.playhead = min(self.project?.duration ?? time.seconds, max(0, time.seconds))
                        if self.timelineFollowsPlayhead { self.revealPlayhead(center: false) }
                    }
                    self.isPlaying = newPlayer.rate != 0
                }
            }
            playerEndObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                object: newPlayer.currentItem, queue: .main) { [weak self, weak newPlayer] _ in
                    Task { @MainActor in
                        guard let self, let newPlayer, self.player === newPlayer else { return }
                        newPlayer.pause(); self.isPlaying = false
                        self.playhead = self.project?.duration ?? 0
                        let position = self.previewPosition(self.playhead, duration: self.playhead)
                        newPlayer.seek(to: CMTime(seconds: position, preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                }
        } catch {
            guard previewRevision == revision, !Task.isCancelled else { return }
            detachPlayerObserver(); player = nil; prepared = nil
            errorMessage = "Preview could not be prepared: \(error.localizedDescription)"
        }
        if previewRevision == revision { preparingPreview = false }
    }

    func detachPlayerObserver() {
        if let playerObserver { observedPlayer?.removeTimeObserver(playerObserver) }
        if let playerEndObserver { NotificationCenter.default.removeObserver(playerEndObserver) }
        playerObserver = nil; observedPlayer = nil
        playerEndObserver = nil
    }

    private func schedulePreview() {
        previewTask?.cancel()
        previewRevision = UUID(); preparingPreview = true; prepared = nil
        player?.pause(); isPlaying = false
        previewTask = Task {
            do { try await Task.sleep(for: .milliseconds(100)) }
            catch { return }
            await rebuildPreview()
        }
    }

    func selectClip(_ clip: TimelineClip, track: TimelineTrack) {
        selectedClipID = clip.id; selectedTrackID = track.id
    }

    private func previewPosition(_ seconds: Double, duration: Double) -> Double {
        // The timeline endpoint is outside the last composition instruction.
        // Show the last frame while keeping the playhead at the requested endpoint.
        min(max(0, seconds), max(0, duration - 1.0 / Double(max(1, recording?.frameRate ?? 30))))
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, let project else { return }
        player?.pause(); isPlaying = false
        playhead = min(max(0, seconds), project.duration)
        if !preparingPreview { player?.seek(to: CMTime(seconds: previewPosition(playhead, duration: project.duration), preferredTimescale: 60000), toleranceBefore: .zero, toleranceAfter: .zero) }
    }

    func togglePlayback() {
        guard phase == .preview, !preparingPreview, let player else { return }
        if player.rate != 0 { player.pause(); isPlaying = false }
        else {
            if playhead >= (project?.duration ?? 0) - 0.02 { seek(to: 0) }
            player.playImmediately(atRate: playbackSpeed); isPlaying = true
        }
    }

    func changeProject(_ change: (inout TimelineProject) throws -> Void) {
        guard canEdit, let original = project, let recording, let store else { return }
        do {
            var next = original
            try change(&next); try next.validate()
            guard next != original else { return }
            next.version = 2
            try store.saveProject(next, for: recording)
            if appearanceAdjustmentOriginal == nil { undoProjects.append(original) }
            if undoProjects.count > 100 { undoProjects.removeFirst() }
            redoProjects = []
            installEditedProject(next)
        } catch { errorMessage = error.localizedDescription }
    }

    func appearanceAdjustmentChanged(_ editing: Bool) {
        if editing { appearanceAdjustmentOriginal = project }
        else if let original = appearanceAdjustmentOriginal {
            appearanceAdjustmentOriginal = nil
            if let project, project != original, project.recordingID == original.recordingID {
                undoProjects.append(original)
                if undoProjects.count > 100 { undoProjects.removeFirst() }
            }
        }
    }

    func importWallpaper() async {
        guard canEdit, let recording else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose a background image"
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        isImportingWallpaper = true
        defer { isImportingWallpaper = false }
        do {
            let filename = try await Task.detached {
                try BackgroundArtwork.importImage(from: url, into: recording.directory)
            }.value
            guard self.recording?.id == recording.id, phase == .preview else { return }
            isImportingWallpaper = false
            changeProject {
                if $0.framing == nil { $0.frameStyle = VideoFrameStyle() }
                $0.wallpaperFilename = filename; $0.backdrop = .image
            }
        } catch { errorMessage = "Couldn’t add background: \(error.localizedDescription)" }
    }

    private func installEditedProject(_ next: TimelineProject) {
        let previousView = viewport
        project = next; exportedURL = nil; editorSaveMessage = "All edits saved"
        if let selectedClipID, next.clip(selectedClipID) == nil { self.selectedClipID = nil }
        if !next.tracks.contains(where: { $0.id == selectedTrackID }) { selectedTrackID = next.tracks.first?.id }
        playhead = min(playhead, next.duration)
        let nextView = previousView.extending(to: next.duration)
        timelineExtent = nextView.duration
        applyViewport(nextView)
        rangeStart = min(rangeStart, next.duration); rangeEnd = min(rangeEnd, next.duration)
        schedulePreview()
    }

    func undoEdit() {
        guard canUndo, let current = project, let previous = undoProjects.last, let recording, let store else { return }
        do {
            try store.saveProject(previous, for: recording)
            undoProjects.removeLast(); redoProjects.append(current); installEditedProject(previous); loadWaveforms()
        } catch { errorMessage = error.localizedDescription }
    }

    func redoEdit() {
        guard canRedo, let current = project, let next = redoProjects.last, let recording, let store else { return }
        do {
            try store.saveProject(next, for: recording)
            redoProjects.removeLast(); undoProjects.append(current); installEditedProject(next); loadWaveforms()
        } catch { errorMessage = error.localizedDescription }
    }

    func snapped(_ seconds: Double) -> Double {
        let fps = Double(max(1, recording?.frameRate ?? 30))
        return (seconds * fps).rounded() / fps
    }

    func splitClip(allTracks: Bool = false) {
        guard allTracks || selectedClipID != nil else { return }
        let target = allTracks ? nil : selectedClipID
        changeProject { _ = try $0.split(at: snapped(playhead), clipID: target) }
    }

    func deleteClip() {
        guard let selectedClipID else { return }
        changeProject { try $0.delete(clipID: selectedClipID) }
    }

    func rippleCut() {
        let start = rangeStart, end = rangeEnd
        let before = project, position = playhead
        changeProject { try $0.rippleCut(from: start, to: end) }
        if project != before { seek(to: position >= end ? position - (end - start) : min(position, start)) }
    }

    func moveClip(_ id: UUID, to position: Double) {
        guard var clip = project?.clip(id) else { return }
        clip.start = max(0, snapped(position)); updateClip(clip)
    }

    func trimClip(_ id: UUID, delta: Double, leading: Bool) {
        guard let clip = trimPreview(id, delta: delta, leading: leading) else { return }
        updateClip(clip)
    }

    func trimPreview(_ id: UUID, delta: Double, leading: Bool) -> TimelineClip? {
        project?.trimmedClip(id, by: snapped(delta), leading: leading,
                            minimumDuration: 1 / Double(max(1, recording?.frameRate ?? 30)))
    }

    func updateClip(_ clip: TimelineClip) {
        var edited = clip
        if let original = project?.clip(clip.id),
           original.sourceStart != clip.sourceStart || original.duration != clip.duration ||
           original.fadeIn != clip.fadeIn || original.fadeOut != clip.fadeOut {
            edited.volumeEnvelope = nil
        }
        changeProject { try $0.update(edited) }
    }

    func updateTrack(_ id: UUID, volume: Double? = nil, mute: Bool? = nil, solo: Bool? = nil) {
        changeProject { project in
            guard let index = project.tracks.firstIndex(where: { $0.id == id }) else { return }
            if let volume { project.tracks[index].volume = volume }
            if let mute { project.tracks[index].isMuted = mute }
            if let solo { project.tracks[index].isSolo = solo }
        }
    }

    func loadWaveforms() {
        waveformTask?.cancel()
        guard let project, let recording else { return }
        waveformTask = Task {
            for source in project.sources where source.kind != .screen && waveformPeaks[source.id] == nil {
                guard !Task.isCancelled else { return }
                do {
                    let waveform = try await AudioWaveform.load(url: recording.directory.appendingPathComponent(source.filename), source: source)
                    guard !Task.isCancelled, self.recording?.id == recording.id else { return }
                    waveformPeaks[source.id] = waveform.peaks
                    waveformErrors.remove(source.id)
                } catch {
                    guard !Task.isCancelled, self.recording?.id == recording.id else { return }
                    waveformErrors.insert(source.id)
                }
            }
        }
    }

    func importAudio() async {
        guard canEdit, let recording, let project else { return }
        let panel = NSOpenPanel()
        panel.title = "Add audio to the timeline"; panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let originalURL = panel.url else { return }
        isImportingAudio = true
        defer { isImportingAudio = false }
        do {
            let filename = "audio-\(UUID().uuidString).\(originalURL.pathExtension)"
            let destination = recording.directory.appendingPathComponent(filename)
            try FileManager.default.copyItem(at: originalURL, to: destination)
            var imported = project
            try await TimelineMedia.appendAudio(filename: filename, directory: recording.directory,
                name: originalURL.deletingPathExtension().lastPathComponent, at: snapped(playhead), to: &imported)
            guard self.recording?.id == recording.id, phase == .preview else { return }
            isImportingAudio = false
            changeProject { $0 = imported }
            selectedTrackID = imported.tracks.last?.id; selectedClipID = imported.tracks.last?.clips.first?.id
            loadWaveforms()
        } catch { errorMessage = "Couldn’t add audio: \(error.localizedDescription)" }
    }
}
