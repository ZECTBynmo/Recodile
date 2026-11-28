import SwiftUI
import RecodileCore

struct TimelineEditorView: View {
    @ObservedObject var model: AppModel
    @State private var showingCut = false
    @State private var overviewDragStart: Double?
    private let labelWidth = 150.0
    private func laneHeight(_ track: TimelineTrack) -> Double { track.kind == .video ? 84 : 60 }

    var body: some View {
        VStack(spacing: 0) {
            editingTools.padding(.horizontal, 14).frame(height: 42)
            Divider()
            GeometryReader { geometry in
                if let project = model.project {
                    let width = max(1, geometry.size.width - labelWidth - 12)
                    let view = model.viewport
                    let scale = width / view.visibleDuration
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Text("\(project.tracks.count) TRACKS").font(.system(size: 10, weight: .semibold))
                                .tracking(1).foregroundStyle(.secondary).frame(width: labelWidth, height: 30, alignment: .leading).padding(.leading, 14).padding(.trailing, -14)
                            ruler(view: view, width: width).frame(width: width, height: 30)
                            Spacer(minLength: 0)
                        }.background(Color(nsColor: .windowBackgroundColor))
                        Divider()
                        ScrollView(.vertical) {
                            VStack(spacing: 0) {
                                ForEach(project.tracks) { track in
                                    HStack(spacing: 0) {
                                        trackLabel(track).frame(width: labelWidth, height: laneHeight(track))
                                        lane(track, view: view, width: width, scale: scale)
                                            .frame(width: width, height: laneHeight(track))
                                    }
                                }
                                if project.tracks.filter({ $0.kind == .audio }).isEmpty {
                                    Button { Task { await model.importAudio() } } label: {
                                        Label("Add music or another audio track", systemImage: "waveform.badge.plus")
                                            .frame(maxWidth: .infinity).padding(16)
                                    }.buttonStyle(.plain).foregroundStyle(.secondary).disabled(!model.canEdit)
                                }
                            }.frame(maxWidth: .infinity, alignment: .topLeading)
                        }.scrollIndicators(.visible)
                    }
                    .coordinateSpace(name: "timelineViewport")
                    .background(alignment: .topLeading) {
                        TimelineInput(model: model, width: width).frame(width: width, height: geometry.size.height).offset(x: labelWidth)
                    }
                }
            }
            Divider()
            navigationBar.padding(.horizontal, 14).frame(height: 38)
            overview.padding(.horizontal, 14).padding(.bottom, 8)
            HStack {
                Text(model.timelinePanMode ? "Drag to pan · V to select clips" : "Drag clips to move · Drag edges to trim · Shift-drag ruler to mark a cut")
                Spacer()
                Text("Scroll sideways to pan · Pinch to zoom")
            }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 8)
        }.background(Color(nsColor: .controlBackgroundColor))
    }

    private var editingTools: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                tool("cursorarrow", label: "Select clips", selected: !model.timelinePanMode) { model.timelinePanMode = false }
                    .help("Select and edit clips (V)")
                tool("hand.draw", label: "Pan timeline", selected: model.timelinePanMode) { model.timelinePanMode = true }
                    .help("Drag the timeline to pan (H)")
            }.padding(3).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
            Divider().frame(height: 20)
            Button { model.splitClip() } label: { Label("Split", systemImage: "scissors") }
                .disabled(!model.canSplitSelected).help("Split selected clip at playhead (⌘B)")
            Menu {
                Button("Split All Tracks at Playhead") { model.splitClip(allTracks: true) }
                    .disabled(model.playhead <= 0 || model.playhead >= (model.project?.duration ?? 0))
            } label: { Image(systemName: "chevron.down") }.menuIndicator(.hidden).fixedSize().disabled(!model.canEdit)
            Button { model.deleteClip() } label: { Label("Delete", systemImage: "trash") }
                .disabled(!model.canEdit || model.selectedClip == nil).help("Delete selected clip, leaving a gap (Delete)")
            Button { showingCut = true } label: { Label("Cut Range…", systemImage: "selection.pin.in.out") }
                .disabled(!model.canEdit).help("Remove a time range from every track and close the gap")
                .popover(isPresented: $showingCut) { cutPopover }
            Spacer(minLength: 8)
            Button { model.undoEdit() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!model.canUndo).help("Undo edit (⌘Z)").accessibilityLabel("Undo edit")
            Button { model.redoEdit() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!model.canRedo).help("Redo edit (⇧⌘Z)").accessibilityLabel("Redo edit")
            Divider().frame(height: 20)
            Button { Task { await model.importAudio() } } label: { Label("Add Audio…", systemImage: "plus") }
                .disabled(!model.canEdit)
        }.buttonStyle(.borderless).font(.system(size: 12)).controlSize(.small)
    }

    private func tool(_ icon: String, label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 27, height: 24)
                .foregroundStyle(selected ? recorderAccent : .secondary)
                .background(selected ? Color(nsColor: .controlBackgroundColor) : .clear, in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).accessibilityLabel(label).accessibilityValue(selected ? "Selected" : "")
    }

    private var navigationBar: some View {
        HStack(spacing: 10) {
            Button { model.panTimeline(to: model.viewport.start - model.viewport.visibleDuration * 0.8) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Pan timeline left").disabled(model.viewport.start <= 0).help("Pan left")
            Button { model.panTimeline(to: model.viewport.start + model.viewport.visibleDuration * 0.8) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Pan timeline right").disabled(model.viewport.start >= model.viewport.maximumStart - 0.0001).help("Pan right")
            Text("\(TimeLabel.timecode(model.viewport.start, fps: model.recording?.frameRate ?? 30)) – \(TimeLabel.timecode(model.viewport.end, fps: model.recording?.frameRate ?? 30))")
                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).monospacedDigit()
            Button { model.revealPlayhead() } label: { Label("Playhead", systemImage: "scope") }.help("Center the playhead in the timeline")
            Toggle(isOn: $model.timelineFollowsPlayhead) { Text("Follow") }.toggleStyle(.checkbox).help("Keep the playhead visible during playback")
            Spacer(minLength: 4)
            Button { model.zoomTimeline(to: model.timelineZoom / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(model.timelineZoom <= 1).accessibilityLabel("Zoom timeline out").help("Zoom out (−)")
            Slider(value: Binding(get: { log2(model.viewport.zoom) }, set: { model.zoomTimeline(to: pow(2, $0)) }),
                   in: 0...max(0.001, log2(model.viewport.maximumZoom)))
                .frame(width: 90).accessibilityLabel("Timeline zoom")
            Button { model.zoomTimeline(to: model.timelineZoom * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                .disabled(model.timelineZoom >= model.viewport.maximumZoom).accessibilityLabel("Zoom timeline in").help("Zoom in (+)")
            Text("\(model.timelineZoom.formatted(.number.precision(.fractionLength(1))))×").monospacedDigit().frame(width: 40, alignment: .trailing)
            Button("Fit") { model.fitTimeline() }.help("Show the whole timeline")
            Button("Selection") { model.zoomToSelectedClip() }.disabled(model.selectedClip == nil).help("Zoom to selected clip")
        }.font(.system(size: 11)).buttonStyle(.borderless).controlSize(.small)
    }

    private var overview: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let view = model.viewport
            let thumbWidth = max(8, width / view.zoom)
            let thumbX = view.maximumStart > 0 ? view.start / view.maximumStart * (width - thumbWidth) : 0
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.06))
                if let project = model.project {
                    Canvas { context, size in
                        for (index, track) in project.tracks.enumerated() {
                            let y = Double(index) / Double(max(1, project.tracks.count)) * (size.height - 4) + 2
                            for clip in track.clips {
                                context.fill(Path(CGRect(x: clip.start / view.duration * size.width, y: y,
                                                         width: max(1, clip.duration / view.duration * size.width), height: max(1, (size.height - 4) / Double(project.tracks.count) - 1))),
                                             with: .color(track.kind == .video ? .blue.opacity(0.35) : recorderAccent.opacity(0.35)))
                            }
                        }
                    }.allowsHitTesting(false)
                }
                RoundedRectangle(cornerRadius: 5).fill(recorderAccent.opacity(0.13))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(recorderAccent.opacity(0.8), lineWidth: 1.5))
                    .overlay { HStack { Capsule().frame(width: 2, height: 10); Spacer(); Capsule().frame(width: 2, height: 10) }.padding(.horizontal, 4).foregroundStyle(recorderAccent) }
                    .frame(width: thumbWidth).offset(x: thumbX)
                Rectangle().fill(.red).frame(width: 2).offset(x: min(width - 2, model.playhead / view.duration * width)).allowsHitTesting(false)
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if overviewDragStart == nil {
                            overviewDragStart = value.startLocation.x >= thumbX && value.startLocation.x <= thumbX + thumbWidth ? view.start :
                                view.panned(to: value.startLocation.x / width * view.duration - view.visibleDuration / 2).start
                        }
                        model.panTimeline(to: (overviewDragStart ?? 0) + value.translation.width / max(1, width - thumbWidth) * view.maximumStart)
                    }.onEnded { _ in overviewDragStart = nil })
                .accessibilityElement(children: .ignore).accessibilityLabel("Timeline overview")
                .accessibilityValue("Showing \(TimeLabel.string(view.start)) to \(TimeLabel.string(view.end))")
                .accessibilityAdjustableAction { model.panTimeline(to: view.start + ($0 == .increment ? 1 : -1) * view.visibleDuration * 0.5) }
                .help("Drag the highlighted window to pan. Click elsewhere to jump there.")
        }.frame(height: 22)
    }

    private func ruler(view: TimelineViewport, width: Double) -> some View {
        let step = view.tickInterval(width: width)
        let ticks = tickTimes(view: view, width: width)
        return ZStack(alignment: .topLeading) {
            Color(nsColor: .windowBackgroundColor)
            ForEach(ticks, id: \.self) { time in
                VStack(alignment: .leading, spacing: 4) {
                    Text(step < 1 ? String(format: "%.2fs", time) : TimeLabel.string(time))
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        .opacity((time - view.start) / view.visibleDuration * width < width - 50 ? 1 : 0)
                    Rectangle().fill(.secondary.opacity(0.35)).frame(width: 1, height: 8)
                }.offset(x: (time - view.start) / view.visibleDuration * width + 3, y: 4)
            }
            if (view.start...view.end).contains(model.playhead) {
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 11)).foregroundStyle(.red)
                    .offset(x: (model.playhead - view.start) / view.visibleDuration * width - 5, y: 18)
            }
        }.clipped().contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if NSEvent.modifierFlags.contains(.shift) {
                    model.rangeStart = model.snapped(view.time(at: min(value.startLocation.x, value.location.x) / width))
                    model.rangeEnd = min(view.duration, model.snapped(view.time(at: max(value.startLocation.x, value.location.x) / width)))
                } else { model.seek(to: view.time(at: value.location.x / width)) }
            }.onEnded { _ in if NSEvent.modifierFlags.contains(.shift), model.rangeEnd > model.rangeStart { showingCut = true } })
            .accessibilityElement(children: .ignore).accessibilityLabel("Timeline ruler")
            .accessibilityValue(TimeLabel.timecode(model.playhead, fps: model.recording?.frameRate ?? 30))
            .accessibilityAdjustableAction { model.stepFrames($0 == .increment ? 1 : -1) }
            .help("Click to seek · Shift-drag to select a range to cut")
    }

    private func tickTimes(view: TimelineViewport, width: Double) -> [Double] {
        let step = view.tickInterval(width: width)
        return stride(from: floor(view.start / step) * step, through: view.end, by: step).map { $0 }
    }

    private func lane(_ track: TimelineTrack, view: TimelineViewport, width: Double, scale: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Color.primary.opacity(0.025)
            ForEach(tickTimes(view: view, width: width), id: \.self) { time in
                Rectangle().fill(.primary.opacity(0.045)).frame(width: 1)
                    .offset(x: (time - view.start) * scale).allowsHitTesting(false)
            }
            TimelineLaneBackground(model: model, viewport: view, width: width)
            ForEach(track.clips.filter { $0.end > view.start && $0.start < view.end }) { clip in
                let visibleStart = max(view.start, clip.start)
                let visibleEnd = min(view.end, clip.end)
                TimelineClipView(model: model, clip: clip, track: track, scale: scale,
                                 visibleStart: visibleStart, visibleEnd: visibleEnd)
                    .offset(x: (visibleStart - view.start) * scale, y: 5)
            }
            if showingCut, model.rangeEnd > model.rangeStart {
                Rectangle().fill(.red.opacity(0.10)).frame(width: (model.rangeEnd - model.rangeStart) * scale)
                    .offset(x: (model.rangeStart - view.start) * scale).allowsHitTesting(false)
            }
            if (view.start...view.end).contains(model.playhead) {
                Rectangle().fill(.red.opacity(0.9)).frame(width: 1).offset(x: (model.playhead - view.start) * scale).allowsHitTesting(false)
            }
        }.clipped().overlay(alignment: .bottom) { Divider() }
    }

    private func trackLabel(_ track: TimelineTrack) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(track.name, systemImage: track.kind == .video ? "video" : "waveform").lineLimit(1).help(track.name)
                .font(.system(size: 12, weight: .medium))
            if track.kind == .audio {
                HStack(spacing: 6) {
                    Toggle("M", isOn: Binding(get: { track.isMuted }, set: { model.updateTrack(track.id, mute: $0) }))
                        .help("Mute \(track.name)").accessibilityLabel("Mute \(track.name)")
                    Toggle("S", isOn: Binding(get: { track.isSolo }, set: { model.updateTrack(track.id, solo: $0) }))
                        .help("Solo \(track.name)").accessibilityLabel("Solo \(track.name)")
                    Text("\(Int(track.volume * 100))%").foregroundStyle(.secondary).padding(.leading, 2)
                }.font(.system(size: 10, weight: .medium)).toggleStyle(.button).controlSize(.mini).disabled(!model.canEdit)
            } else {
                Text(model.recording?.cameraURL == nil ? "\(model.recording?.frameRate ?? 30) fps" : "Camera linked")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(model.selectedTrackID == track.id ? recorderAccent.opacity(0.08) : Color(nsColor: .controlBackgroundColor))
            .contentShape(Rectangle()).onTapGesture {
                if let clip = track.clips.first { model.selectClip(clip, track: track) }
                else { model.selectedTrackID = track.id; model.selectedClipID = nil }
            }.overlay(alignment: .bottom) { Divider() }
    }

    private var cutPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cut a range from all tracks").font(.headline)
            Text("Remove this interval and close the gap. Video, camera, and audio stay aligned.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("From").frame(width: 40, alignment: .leading)
                TextField("Start seconds", value: $model.rangeStart, format: .number.precision(.fractionLength(3))).textFieldStyle(.roundedBorder)
                Button("Playhead") { model.rangeStart = model.playhead }
            }
            HStack {
                Text("To").frame(width: 40, alignment: .leading)
                TextField("End seconds", value: $model.rangeEnd, format: .number.precision(.fractionLength(3))).textFieldStyle(.roundedBorder)
                Button("Playhead") { model.rangeEnd = model.playhead }
            }
            HStack {
                Text("Seconds · Undo available").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { showingCut = false }
                Button("Cut Range") { model.rippleCut(); showingCut = false }.buttonStyle(.borderedProminent)
                    .disabled(model.rangeStart < 0 || model.rangeEnd <= model.rangeStart || model.rangeEnd > (model.project?.duration ?? 0))
            }
        }.padding(20).frame(width: 360)
    }
}

private struct TimelineLaneBackground: View {
    @ObservedObject var model: AppModel
    let viewport: TimelineViewport
    let width: Double
    @State private var panStart: Double?
    var body: some View {
        Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                if model.timelinePanMode {
                    if panStart == nil { panStart = viewport.start }
                    model.panTimeline(to: (panStart ?? 0) - value.translation.width / width * viewport.visibleDuration)
                } else { model.seek(to: viewport.time(at: value.location.x / width)) }
            }.onEnded { _ in panStart = nil })
    }
}

private struct TimelineClipView: View {
    @ObservedObject var model: AppModel
    let clip: TimelineClip
    let track: TimelineTrack
    let scale: Double
    let visibleStart: Double
    let visibleEnd: Double
    @GestureState private var drag: CGFloat = 0
    @GestureState private var leftTrim: Double?
    @GestureState private var rightTrim: Double?
    @State private var panStart: Double?
    private var selected: Bool { model.selectedClipID == clip.id }
    private var color: Color { track.kind == .video ? .blue : recorderAccent }
    private var isVideo: Bool { track.kind == .video }

    var body: some View {
        let preview = leftTrim.flatMap { model.trimPreview(clip.id, delta: $0, leading: true) }
            ?? rightTrim.flatMap { model.trimPreview(clip.id, delta: $0, leading: false) } ?? clip
        let shownStart = max(model.viewport.start, preview.start)
        let shownEnd = min(model.viewport.end, preview.end)
        let width = max(3, (shownEnd - shownStart) * scale)
        let height = isVideo ? 74.0 : 50.0
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 5).fill(color.opacity(selected ? 0.32 : 0.20))
            if isVideo, let recording = model.recording, let source = model.project?.source(clip.sourceID) {
                TimelineFilmstrip(thumbnails: model.timelineThumbnails, url: recording.directory.appendingPathComponent(source.filename),
                                  clip: clip, visibleStart: shownStart, visibleDuration: max(0.001, shownEnd - shownStart), scale: scale,
                                  fps: max(1, recording.frameRate))
                    .offset(y: 22)
            } else if !isVideo {
                if let peaks = model.waveformPeaks[clip.sourceID], let source = model.project?.source(clip.sourceID) {
                    WaveformView(peaks: peaks, source: source, clip: clip, visibleStart: shownStart, visibleEnd: shownEnd)
                        .foregroundStyle(color).padding(.horizontal, 5).frame(height: 29).offset(y: 23)
                } else {
                    Text(model.waveformErrors.contains(clip.sourceID) ? "Waveform unavailable" : "Loading waveform…")
                        .font(.system(size: 9)).foregroundStyle(.secondary).padding(.horizontal, 8).offset(y: 29)
                }
            }
            HStack(spacing: 6) {
                Text(track.name).fontWeight(.medium).lineLimit(1)
                if width > 180 { Text(TimeLabel.timecode(preview.duration, fps: model.recording?.frameRate ?? 30)).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: 0)
            }.font(.system(size: 10)).padding(.horizontal, 9).frame(height: 22)
                .background(color.opacity(0.15))
            if !model.timelinePanMode {
                HStack(spacing: 0) {
                    if abs(visibleStart - clip.start) < 0.0001 { edge(leading: true, height: height) }
                    Spacer(minLength: 0)
                    if abs(visibleEnd - clip.end) < 0.0001 { edge(leading: false, height: height) }
                }.frame(height: height)
            }
        }.frame(width: width, height: height).clipShape(RoundedRectangle(cornerRadius: 5))
            .opacity(!isVideo && model.project?.audible(track) == false ? 0.4 : 1)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? color : color.opacity(0.35), lineWidth: selected ? 2 : 1))
            .offset(x: drag + (shownStart - visibleStart) * scale)
            .transaction { $0.animation = nil }
            .onTapGesture(coordinateSpace: .local) { point in
                guard !model.timelinePanMode else { return }
                model.selectClip(clip, track: track)
                model.seek(to: visibleStart + point.x / scale)
            }
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("timelineViewport"))
                .updating($drag) { value, state, _ in
                    if model.canEdit && !model.timelinePanMode { state = max(-clip.start * scale, value.translation.width) }
                }
                .onChanged { value in
                    if model.timelinePanMode {
                        if panStart == nil { panStart = model.timelineStart }
                        model.panTimeline(to: (panStart ?? 0) - value.translation.width / scale)
                    } else { model.selectClip(clip, track: track) }
                }
                .onEnded { value in
                    if model.canEdit && !model.timelinePanMode { model.moveClip(clip.id, to: clip.start + value.translation.width / scale) }
                    panStart = nil
                })
            .contextMenu {
                Button("Split at Playhead") { model.selectClip(clip, track: track); model.splitClip() }
                    .disabled(model.playhead <= clip.start || model.playhead >= clip.end)
                Button("Zoom to Clip") { model.selectClip(clip, track: track); model.zoomToSelectedClip() }
                Button("Delete Clip") { model.selectClip(clip, track: track); model.deleteClip() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(track.name) clip at \(clip.start.formatted(.number.precision(.fractionLength(2)))) seconds, duration \(clip.duration.formatted(.number.precision(.fractionLength(2)))) seconds")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.selectClip(clip, track: track); model.seek(to: clip.start) }
            .help("\(track.name) · Click to select and seek · Drag to move · Drag edges to trim")
    }

    private func edge(leading: Bool, height: Double) -> some View {
        Capsule().fill(selected ? .white.opacity(0.9) : color.opacity(0.7)).frame(width: 3, height: 22)
            .frame(width: 10, height: height).background(selected ? color.opacity(0.5) : .clear).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("timelineViewport"))
                .updating(leading ? $leftTrim : $rightTrim) { value, state, _ in
                    guard model.canEdit else { return }
                    state = value.translation.width / scale
                }
                .onChanged { _ in model.selectClip(clip, track: track) }
                .onEnded { if model.canEdit { model.trimClip(clip.id, delta: $0.translation.width / scale, leading: leading) } })
    }
}

private struct WaveformView: View {
    let peaks: [Float]
    let source: TimelineSource
    let clip: TimelineClip
    let visibleStart: Double
    let visibleEnd: Double
    var body: some View {
        Canvas { context, size in
            let bars = max(1, min(1200, Int(size.width / 3)))
            var path = Path()
            for i in 0..<bars {
                let clipTime = visibleStart - clip.start + Double(i) / Double(bars) * (visibleEnd - visibleStart)
                let sourceTime = clip.sourceStart - source.availableStart + clipTime
                let index = min(peaks.count - 1, max(0, Int(sourceTime / source.duration * Double(peaks.count))))
                let gain = clip.gain(at: clipTime) * clip.volume
                let height = max(1, min(size.height, CGFloat(sqrt(peaks[index]) * Float(gain)) * size.height))
                path.addRect(CGRect(x: CGFloat(i) / CGFloat(bars) * size.width, y: (size.height - height) / 2, width: 1.7, height: height))
            }
            context.fill(path, with: .foreground)
        }.allowsHitTesting(false)
    }
}
