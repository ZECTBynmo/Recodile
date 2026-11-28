import Foundation

/// Time-based viewport shared by zoom, pan, ruler, and overview navigation.
public struct TimelineViewport: Equatable, Sendable {
    public let duration: Double
    public let zoom: Double
    public let start: Double
    public var visibleDuration: Double { duration / zoom }
    public var end: Double { start + visibleDuration }
    public var maximumStart: Double { max(0, duration - visibleDuration) }
    public var maximumZoom: Double { max(1, duration / 0.25) }

    public init(duration: Double, zoom: Double = 1, start: Double = 0) {
        let duration = duration.isFinite ? max(0.1, duration) : 0.1
        self.duration = duration
        self.zoom = min(max(1, zoom.isFinite ? zoom : 1), max(1, duration / 0.25))
        self.start = min(max(0, start.isFinite ? start : 0), max(0, duration - duration / self.zoom))
    }
    public func panned(to start: Double) -> Self { Self(duration: duration, zoom: zoom, start: start) }
    /// Edits can change the project duration without moving the user's ruler or changing seconds per pixel.
    public func extending(to duration: Double) -> Self {
        let extent = max(self.duration, duration)
        return Self(duration: extent, zoom: extent / visibleDuration, start: start)
    }
    public func zoomed(to zoom: Double, anchor: Double) -> Self {
        let fraction = min(1, max(0, (anchor - start) / visibleDuration))
        let next = Self(duration: duration, zoom: zoom)
        return next.panned(to: anchor - fraction * next.visibleDuration)
    }
    public func centered(on time: Double) -> Self { panned(to: time - visibleDuration / 2) }
    public func time(at fraction: Double) -> Double { min(duration, max(0, start + fraction * visibleDuration)) }

    /// Human-readable ticks maintain spacing at every zoom level, including subsecond edits.
    public func tickInterval(width: Double) -> Double {
        let desired = visibleDuration * 85 / max(1, width)
        let magnitude = pow(10, floor(log10(max(0.001, desired))))
        return ([1.0, 2, 5, 10].first { $0 * magnitude >= desired } ?? 10) * magnitude
    }
}

public extension TimeLabel {
    static func timecode(_ seconds: Double, fps: Int) -> String {
        let rate = max(1, fps)
        let frames = Int((max(0, seconds.isFinite ? seconds : 0) * Double(rate)).rounded())
        return String(format: "%02d:%02d:%02d", frames / rate / 60, frames / rate % 60, frames % rate)
    }
}
