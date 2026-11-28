import Foundation
import CoreGraphics

public enum CaptureKind: String, CaseIterable, Identifiable, Codable {
    case display = "Display", window = "Window", area = "Area"
    public var id: Self { self }
    public var symbol: String {
        switch self {
        case .display: "display"
        case .window: "macwindow"
        case .area: "viewfinder"
        }
    }
}

public struct Recording: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var duration: Double
    public var width: Int
    public var height: Int
    public var frameRate: Int
    public var cameraOffset: Double?
    /// nil identifies older/imported recordings whose audio lives in screen.mp4.
    public var audioSources: [RecordedAudio]?
    public var directory: URL

    public var screenURL: URL { directory.appendingPathComponent("screen.mp4") }
    public var cameraURL: URL? {
        cameraOffset == nil ? nil : directory.appendingPathComponent("camera.mov")
    }

    public init(id: UUID = UUID(), title: String, duration: Double = 0,
                width: Int = 0, height: Int = 0, frameRate: Int = 30,
                cameraOffset: Double? = nil, audioSources: [RecordedAudio]? = nil, directory: URL) {
        self.id = id
        self.title = title
        self.createdAt = Date()
        self.duration = duration
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.cameraOffset = cameraOffset
        self.audioSources = audioSources
        self.directory = directory
    }
}

public struct RecordedAudio: Codable, Equatable, Sendable {
    public var kind: TimelineSource.Kind
    public var filename: String
    public var offset: Double
    public init(kind: TimelineSource.Kind, filename: String, offset: Double) {
        self.kind = kind; self.filename = filename; self.offset = offset
    }
}

public struct RecordingStore {
    public let root: URL

    public init(root: URL? = nil) throws {
        self.root = try root ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true
        ).appendingPathComponent("Recodile/Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)
    }

    public func create(title: String, frameRate: Int) throws -> Recording {
        let id = UUID()
        let directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return Recording(id: id, title: title, frameRate: frameRate, directory: directory)
    }

    public func save(_ recording: Recording) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(recording).write(
            to: recording.directory.appendingPathComponent("recording.json"), options: .atomic)
    }

    public func load() throws -> [Recording] {
        let directories = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey])
        return directories.compactMap { directory in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("recording.json")),
                  var recording = try? JSONDecoder().decode(Recording.self, from: data),
                  FileManager.default.fileExists(atPath: directory.appendingPathComponent("screen.mp4").path)
            else { return nil }
            // Resolve relative to the actual location, so moving the library remains safe.
            recording.directory = directory
            return recording
        }.sorted { $0.createdAt > $1.createdAt }
    }

    public func saveProject(_ project: TimelineProject, for recording: Recording) throws {
        try project.validate()
        guard project.recordingID == recording.id else { throw TimelineError.wrongRecording }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(project).write(to: recording.directory.appendingPathComponent("edits.json"), options: .atomic)
    }

    public func loadProject(for recording: Recording) throws -> TimelineProject? {
        let url = recording.directory.appendingPathComponent("edits.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let project = try JSONDecoder().decode(TimelineProject.self, from: Data(contentsOf: url))
        guard project.recordingID == recording.id else { throw TimelineError.wrongRecording }
        try project.validate()
        return project
    }
}

public enum CaptureGeometry {
    public static func pixelSize(points: CGSize, scale: Double, maximumDimension: Double = 3840) -> CGSize {
        let width = max(2, points.width * scale)
        let height = max(2, points.height * scale)
        let factor = min(1, maximumDimension / max(width, height))
        return CGSize(width: max(2, floor(width * factor / 2) * 2),
                      height: max(2, floor(height * factor / 2) * 2))
    }

    /// Converts a bottom-left AppKit selection to display-local, top-left capture coordinates.
    public static func captureRect(selection: CGRect, displaySize: CGSize) -> CGRect {
        let bounded = selection.standardized.intersection(CGRect(origin: .zero, size: displaySize))
        guard !bounded.isNull else { return .zero }
        return CGRect(x: bounded.minX, y: displaySize.height - bounded.maxY,
                      width: bounded.width, height: bounded.height)
    }
}

public enum TimeLabel {
    public static func string(_ seconds: Double) -> String {
        let value = Int(max(0, seconds.isFinite ? seconds : 0))
        if value >= 3600 { return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60) }
        return String(format: "%02d:%02d", value / 60, value % 60)
    }
}
