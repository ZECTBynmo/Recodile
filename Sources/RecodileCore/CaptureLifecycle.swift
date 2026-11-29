import Foundation

/// Owns stop notification and transport shutdown. File writers finalize separately,
/// even when the capture service has already stopped or fails during stopCapture.
@MainActor
public final class CaptureLifecycle {
    public enum StopReason: Equatable {
        case sourceClosed
        case interrupted(String)
    }

    public private(set) var stopRequested = false
    public private(set) var streamStopped = false
    public private(set) var stopReason: StopReason?
    public private(set) var transportError: Error?

    /// Install after the caller enters its recording phase. Events during startup
    /// are retained and delivered once the caller is ready to save the take.
    public var onAutomaticStop: (() -> Void)? {
        didSet { notifyStopIfNeeded() }
    }
    private var notifiedStop = false

    public init() {}

    public func sourceDidClose() {
        stopReason = .sourceClosed
        notifyStopIfNeeded()
    }

    public func streamDidStop(error: Error) {
        streamStopped = true
        transportError = error
        if stopReason == nil { stopReason = .interrupted(error.localizedDescription) }
        notifyStopIfNeeded()
    }

    public func writerDidFail(error: Error) {
        if stopReason == nil { stopReason = .interrupted(error.localizedDescription) }
        notifyStopIfNeeded()
    }

    public func stopStream(using stop: () async throws -> Void) async {
        guard !stopRequested else { return }
        stopRequested = true
        guard !streamStopped else { return }
        do { try await stop() }
        catch {
            // A stop can race window closure or service termination. Preserve the
            // diagnostic, but still let the caller drain and finalize local media.
            transportError = error
        }
    }

    private func notifyStopIfNeeded() {
        guard stopReason != nil, !stopRequested, !notifiedStop, let onAutomaticStop else { return }
        notifiedStop = true
        onAutomaticStop()
    }
}
