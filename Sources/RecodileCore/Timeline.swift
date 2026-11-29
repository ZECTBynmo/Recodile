import Foundation

public struct TimelineSource: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case screen, systemAudio, microphone, embeddedAudio, importedAudio
        public var label: String {
            switch self {
            case .screen: "Screen"
            case .systemAudio: "System audio"
            case .microphone: "Microphone"
            case .embeddedAudio: "Recorded audio"
            case .importedAudio: "Imported audio"
            }
        }
    }
    public var id: UUID
    public var kind: Kind
    public var filename: String
    public var trackIndex: Int
    public var availableStart: Double
    public var duration: Double
    public var end: Double { availableStart + duration }
    public init(id: UUID = UUID(), kind: Kind, filename: String, trackIndex: Int = 0,
                availableStart: Double = 0, duration: Double) {
        self.id = id; self.kind = kind; self.filename = filename; self.trackIndex = trackIndex
        self.availableStart = availableStart; self.duration = duration
    }
}

public struct TimelineClip: Codable, Equatable, Identifiable, Sendable {
    public struct GainPoint: Codable, Equatable, Sendable {
        public var time: Double
        public var level: Double
        public init(time: Double, level: Double) { self.time = time; self.level = level }
    }
    public var id: UUID
    public var sourceID: UUID
    public var start: Double
    public var sourceStart: Double
    public var duration: Double
    public var volume: Double = 1
    public var fadeIn: Double = 0
    public var fadeOut: Double = 0
    /// Cuts preserve the original fade curve, including cuts partway through a fade.
    public var volumeEnvelope: [GainPoint]?
    public var end: Double { start + duration }
    public init(id: UUID = UUID(), sourceID: UUID, start: Double = 0, sourceStart: Double = 0, duration: Double) {
        self.id = id; self.sourceID = sourceID; self.start = start; self.sourceStart = sourceStart; self.duration = duration
    }
    public var envelope: [GainPoint] {
        if let volumeEnvelope { return volumeEnvelope }
        var points = [GainPoint(time: 0, level: fadeIn > 0 ? 0 : 1)]
        if fadeIn > 0 { points.append(GainPoint(time: fadeIn, level: 1)) }
        if fadeOut > 0, duration - fadeOut > (points.last?.time ?? 0) {
            points.append(GainPoint(time: duration - fadeOut, level: 1))
        }
        if duration > (points.last?.time ?? 0) { points.append(GainPoint(time: duration, level: fadeOut > 0 ? 0 : 1)) }
        return points
    }
    public func gain(at seconds: Double) -> Double {
        let points = envelope
        guard let first = points.first, let last = points.last else { return 1 }
        if seconds <= first.time { return first.level }
        if seconds >= last.time { return last.level }
        for index in 1..<points.count where seconds <= points[index].time {
            let a = points[index - 1], b = points[index]
            return a.level + (b.level - a.level) * (seconds - a.time) / (b.time - a.time)
        }
        return last.level
    }
    public func slice(from lower: Double, to upper: Double, at position: Double) -> TimelineClip {
        var result = self
        result.start = position; result.sourceStart += lower; result.duration = upper - lower
        result.fadeIn = max(0, min(fadeIn, upper) - lower)
        result.fadeOut = max(0, upper - max(lower, duration - fadeOut))
        result.volumeEnvelope = [GainPoint(time: 0, level: gain(at: lower))]
            + envelope.filter { $0.time > lower && $0.time < upper }.map { GainPoint(time: $0.time - lower, level: $0.level) }
            + [GainPoint(time: upper - lower, level: gain(at: upper))]
        return result
    }
}

public struct TimelineTrack: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case video, audio }
    public var id: UUID
    public var name: String
    public var kind: Kind
    public var clips: [TimelineClip]
    public var volume: Double = 1
    public var isMuted = false
    public var isSolo = false
    public init(id: UUID = UUID(), name: String, kind: Kind, clips: [TimelineClip]) {
        self.id = id; self.name = name; self.kind = kind; self.clips = clips
    }
}

public enum TimelineError: LocalizedError {
    case invalidProject, unsupportedVersion, wrongRecording, missingSource, invalidClip, overlap, noVideo, invalidRange
    public var errorDescription: String? {
        switch self {
        case .invalidProject: "This edit project contains invalid track or source data."
        case .unsupportedVersion: "This edit project was saved by a newer version of Recodile."
        case .wrongRecording: "These edits belong to another recording."
        case .missingSource: "A source file or media track is missing. Restore it before editing or exporting."
        case .invalidClip: "Keep clips within their source media, with a nonempty duration and nonnegative positions."
        case .overlap: "Clips on the same track can’t overlap. Move the clip into a gap or trim its edge first."
        case .noVideo: "Keep at least one video clip in the timeline."
        case .invalidRange: "Choose a nonempty range inside the timeline."
        }
    }
}

public struct TimelineProject: Codable, Equatable, Sendable {
    public var version = 2
    public var recordingID: UUID
    public var sources: [TimelineSource]
    public var tracks: [TimelineTrack]
    public var backdrop: Backdrop = .none
    public var showCamera = true
    public var wallpaperFilename: String?
    // Missing in version-1 projects: preserve the original square, unshadowed frame.
    public var framing: VideoFrameStyle? = VideoFrameStyle()
    public var frameStyle: VideoFrameStyle {
        get { framing ?? .legacy }
        set { framing = newValue; version = 2 }
    }
    public var duration: Double { tracks.flatMap(\.clips).map(\.end).max() ?? 0 }
    public init(recordingID: UUID, sources: [TimelineSource], tracks: [TimelineTrack]) {
        self.recordingID = recordingID; self.sources = sources; self.tracks = tracks
    }
    public func source(_ id: UUID) -> TimelineSource? { sources.first { $0.id == id } }
    public func location(of clipID: UUID) -> (track: Int, clip: Int)? {
        for t in tracks.indices {
            if let c = tracks[t].clips.firstIndex(where: { $0.id == clipID }) { return (t, c) }
        }
        return nil
    }
    public func clip(_ id: UUID) -> TimelineClip? {
        guard let p = location(of: id) else { return nil }
        return tracks[p.track].clips[p.clip]
    }
    public func validate() throws {
        guard (1...2).contains(version) else { throw TimelineError.unsupportedVersion }
        try frameStyle.validate()
        if let filename = wallpaperFilename {
            guard !filename.isEmpty, filename == URL(fileURLWithPath: filename).lastPathComponent,
                  ![".", ".."].contains(filename), !filename.contains("/"), !filename.contains("\\") else { throw TimelineError.invalidProject }
        }
        if backdrop == .image, wallpaperFilename == nil { throw TimelineError.missingSource }
        guard Set(sources.map(\.id)).count == sources.count,
              Set(tracks.map(\.id)).count == tracks.count,
              tracks.filter({ $0.kind == .video }).count == 1 else { throw TimelineError.invalidProject }
        for s in sources {
            guard !s.filename.isEmpty, s.filename == URL(fileURLWithPath: s.filename).lastPathComponent,
                  ![".", ".."].contains(s.filename), !s.filename.contains("/"), !s.filename.contains("\\"),
                  s.trackIndex >= 0, s.availableStart.isFinite, s.availableStart >= 0,
                  s.duration.isFinite, s.duration > 0, s.end.isFinite else { throw TimelineError.invalidProject }
        }
        var clipIDs = Set<UUID>()
        for t in tracks {
            guard t.volume.isFinite, (0...2).contains(t.volume) else { throw TimelineError.invalidProject }
            var previousEnd = 0.0
            for c in t.clips.sorted(by: { $0.start < $1.start }) {
                guard let s = source(c.sourceID) else { throw TimelineError.missingSource }
                guard (t.kind == .video) == (s.kind == .screen), clipIDs.insert(c.id).inserted,
                      c.start.isFinite, c.sourceStart.isFinite, c.duration.isFinite,
                      c.start >= 0, c.duration >= 1.0 / 600, c.end.isFinite,
                      c.sourceStart >= s.availableStart - 0.002,
                      c.sourceStart + c.duration <= s.end + 0.002,
                      c.volume.isFinite, (0...2).contains(c.volume),
                      c.fadeIn.isFinite, c.fadeOut.isFinite, c.fadeIn >= 0, c.fadeOut >= 0,
                      c.fadeIn + c.fadeOut <= c.duration + 0.002 else { throw TimelineError.invalidClip }
                guard c.start >= previousEnd - 0.002 else { throw TimelineError.overlap }
                if let points = c.volumeEnvelope {
                    guard points.count >= 2, abs(points[0].time) < 0.00001,
                          abs(points[points.count - 1].time - c.duration) < 0.002 else { throw TimelineError.invalidClip }
                    for (index, point) in points.enumerated() {
                        guard point.time.isFinite, point.level.isFinite, (0...1).contains(point.level),
                              index == 0 || point.time > points[index - 1].time else { throw TimelineError.invalidClip }
                    }
                }
                previousEnd = c.end
            }
        }
        guard tracks.contains(where: { $0.kind == .video && !$0.clips.isEmpty }) else { throw TimelineError.noVideo }
        guard duration.isFinite, duration >= 0.1 else { throw TimelineError.invalidProject }
    }

    public mutating func update(_ clip: TimelineClip) throws {
        guard let p = location(of: clip.id) else { throw TimelineError.invalidClip }
        var candidate = self
        candidate.tracks[p.track].clips[p.clip] = clip
        try candidate.validate()
        self = candidate
    }

    /// Shared by the drag preview and committed edit: a trim stops at media, track, and timeline boundaries.
    public func trimmedClip(_ id: UUID, by delta: Double, leading: Bool, minimumDuration: Double) -> TimelineClip? {
        guard delta.isFinite, let location = location(of: id) else { return nil }
        var clip = tracks[location.track].clips[location.clip]
        guard let source = source(clip.sourceID) else { return nil }
        let neighbors = tracks[location.track].clips.filter { $0.id != id }
        let minimum = min(clip.duration, max(1.0 / 600, minimumDuration))
        if leading {
            let previousEnd = neighbors.filter { $0.end <= clip.start + 0.002 }.map(\.end).max() ?? 0
            let lower = max(previousEnd - clip.start, source.availableStart - clip.sourceStart)
            let change = min(clip.duration - minimum, max(lower, delta))
            clip.start += change; clip.sourceStart += change; clip.duration -= change
        } else {
            let nextStart = neighbors.filter { $0.start >= clip.end - 0.002 }.map(\.start).min() ?? .greatestFiniteMagnitude
            let maximum = min(source.end - clip.sourceStart, nextStart - clip.start)
            clip.duration = min(maximum, max(minimum, clip.duration + delta))
        }
        clip.fadeIn = min(clip.fadeIn, clip.duration)
        clip.fadeOut = min(clip.fadeOut, clip.duration - clip.fadeIn)
        if clip != self.clip(id) { clip.volumeEnvelope = nil }
        return clip
    }

    @discardableResult public mutating func split(at time: Double, clipID: UUID? = nil) throws -> UUID? {
        guard time.isFinite, time > 0, time < duration else { throw TimelineError.invalidRange }
        var candidate = self
        var newID: UUID?
        for t in candidate.tracks.indices {
            var result: [TimelineClip] = []
            for clip in candidate.tracks[t].clips {
                guard (clipID == nil || clip.id == clipID), time - clip.start >= 1.0 / 600,
                      clip.end - time >= 1.0 / 600 else { result.append(clip); continue }
                let left = clip.slice(from: 0, to: time - clip.start, at: clip.start)
                var right = clip.slice(from: time - clip.start, to: clip.duration, at: time)
                right.id = UUID()
                result += [left, right]; newID = right.id
            }
            candidate.tracks[t].clips = result
        }
        try candidate.validate(); self = candidate
        return newID
    }

    public mutating func delete(clipID: UUID) throws {
        var candidate = self
        for t in candidate.tracks.indices { candidate.tracks[t].clips.removeAll { $0.id == clipID } }
        try candidate.validate(); self = candidate
    }

    /// Removes the same interval from every lane, preserving synchronization after the cut.
    public mutating func rippleCut(from start: Double, to end: Double) throws {
        guard start.isFinite, end.isFinite, start >= 0, end <= duration + 0.002,
              end - start >= 1.0 / 600 else { throw TimelineError.invalidRange }
        var candidate = self
        let removed = end - start
        for t in candidate.tracks.indices {
            var result: [TimelineClip] = []
            for clip in candidate.tracks[t].clips {
                if clip.end <= start { result.append(clip) }
                else if clip.start >= end {
                    var moved = clip; moved.start -= removed; result.append(moved)
                } else {
                    if start - clip.start >= 1.0 / 600 {
                        result.append(clip.slice(from: 0, to: start - clip.start, at: clip.start))
                    }
                    if clip.end - end >= 1.0 / 600 {
                        var right = clip.slice(from: end - clip.start, to: clip.duration, at: start)
                        if clip.start < start { right.id = UUID() }
                        result.append(right)
                    }
                }
            }
            candidate.tracks[t].clips = result
        }
        try candidate.validate(); self = candidate
    }

    public func audible(_ track: TimelineTrack) -> Bool {
        let hasSolo = tracks.contains { $0.kind == .audio && $0.isSolo }
        return !track.isMuted && (!hasSolo || track.isSolo)
    }
}
