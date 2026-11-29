import AppKit
import AVFoundation
import ScreenCaptureKit
import RecodileCore

struct CaptureSource: Identifiable {
    let id: String
    let name: String
    let detail: String
    let display: SCDisplay?
    let window: SCWindow?
    let application: NSImage?

    var symbol: String { window == nil ? "display" : "macwindow" }
}

struct CaptureOptions {
    var kind: CaptureKind = .display
    var sourceID: String?
    var region: CGRect?
    var microphoneID: String = "off"
    var cameraID: String = "off"
    var systemAudio = true
    var showsCursor = true
    var showClicks = false
    var frameRate = 30
    var countdown = true
}

@MainActor
enum CaptureCatalog {
    // ScreenCaptureKit's backgroundColor is an assign property, not retained.
    // Keep the color alive through configuration copying and the entire capture.
    private static let captureBackground = CGColor(gray: 0, alpha: 1)
    static func sources() async throws -> (displays: [CaptureSource], windows: [CaptureSource], ownApp: SCRunningApplication?) {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let ownApp = content.applications.first { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let displays = content.displays.map { display in
            let screen = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID
            }
            return CaptureSource(id: "display-\(display.displayID)", name: screen?.localizedName ?? "Display \(display.displayID)",
                                 detail: "\(display.width) × \(display.height)", display: display, window: nil, application: nil)
        }
        let windows = content.windows.filter {
            $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60 &&
            $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier &&
            !($0.title ?? "").isEmpty
        }.sorted {
            ($0.owningApplication?.applicationName ?? "", $0.title ?? "") <
            ($1.owningApplication?.applicationName ?? "", $1.title ?? "")
        }.map { window in
            CaptureSource(id: "window-\(window.windowID)", name: window.title ?? "Untitled window",
                          detail: window.owningApplication?.applicationName ?? "Window", display: nil, window: window,
                          application: window.owningApplication.flatMap { NSRunningApplication(processIdentifier: $0.processID)?.icon })
        }
        return (displays, windows, ownApp)
    }

    static func filter(for source: CaptureSource, ownApp: SCRunningApplication?) throws -> SCContentFilter {
        if let window = source.window { return SCContentFilter(desktopIndependentWindow: window) }
        guard let display = source.display else { throw MediaError.captureFailed("Choose a display or window to record.") }
        return SCContentFilter(display: display, excludingApplications: ownApp.map { [$0] } ?? [], exceptingWindows: [])
    }

    static func configuration(filter: SCContentFilter, options: CaptureOptions) -> SCStreamConfiguration {
        let size = options.kind == .area ? (options.region?.size ?? filter.contentRect.size) : filter.contentRect.size
        return configuration(size: size, scale: Double(filter.pointPixelScale), options: options)
    }

    static func configuration(size: CGSize, scale: Double, options: CaptureOptions) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let pixels = CaptureGeometry.pixelSize(points: size, scale: scale)
        config.width = Int(pixels.width)
        config.height = Int(pixels.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(options.frameRate))
        config.queueDepth = 5
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = options.showsCursor
        config.showMouseClicks = options.showClicks
        config.ignoreShadowsSingleWindow = true
        config.backgroundColor = captureBackground
        // Own audio capture independently of the source window. ScreenCaptureKit's
        // audio teardown crashed replayd when the captured app exited on macOS 26.
        config.capturesAudio = false
        config.captureMicrophone = false
        if options.kind == .area, let region = options.region { config.sourceRect = region }
        return config
    }

    static var microphones: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }
    static var cameras: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified).devices
    }

    static func authorize(_ type: AVMediaType) async throws {
        let granted: Bool
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: granted = true
        case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: type)
        default: granted = false
        }
        if !granted {
            throw MediaError.captureFailed("Enable \(type == .audio ? "Microphone" : "Camera") access for Recodile in System Settings → Privacy & Security, then try again.")
        }
    }
}
