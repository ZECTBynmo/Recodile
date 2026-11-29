import Foundation

/// Serialize source screenshots, coalesce rapid selection changes, and drain the
/// active request before starting a recording. Cancelling a Swift task alone does
/// not guarantee that the system's screenshot operation has finished.
@MainActor
public final class CapturePreviewGate {
    private var operation: Task<Void, Never>?
    private var pending: (@MainActor () async -> Void)?
    private var suspended = false

    public init() {}

    public func resume() { suspended = false }

    public func run(_ body: @escaping @MainActor () async -> Void) async {
        guard !suspended else { return }
        pending = body
        if let operation {
            await operation.value
            return
        }
        let task = Task { [self] in
            while !suspended, let next = pending {
                pending = nil
                await next()
            }
            operation = nil
        }
        operation = task
        await task.value
    }

    public func suspendAndDrain() async {
        suspended = true
        pending = nil
        await operation?.value
    }
}
