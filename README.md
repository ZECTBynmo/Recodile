# Recodile

A native macOS recorder built with Swift, SwiftUI, AppKit, ScreenCaptureKit, and AVFoundation. No third-party runtime dependencies.

## Run

Requires macOS 15+ and Xcode 16+ with its command-line tools installed. The scripts use `/Applications/Xcode.app` without changing your global `xcode-select` setting. Set `DEVELOPER_DIR` if Xcode is elsewhere.

```sh
./scripts/build.sh --run
```

This builds and ad-hoc signs `build/Recodile.app`. Launch this app bundle, rather than `swift run`, so macOS can associate recording, microphone, and camera permissions with the correct app identity.

Alternatively, open `Recodile.xcodeproj`, select **Recodile**, and run. The app target uses the local `RecodileCore` Swift package. New files in `Sources/Recodile` are picked up automatically by Xcode.

## Recording flow

1. Allow Recodile in **System Settings → Privacy & Security → Screen & System Audio Recording**. If macOS asks, quit and reopen Recodile. Refresh sources after changing permissions.
2. Choose **Display**, **Window**, or **Area**. Area selection supports dragging on the selected display and Escape to cancel.
3. Optionally select a microphone and camera. Selecting a microphone requests access and starts an input-level meter while the expanded recorder is visible; it doesn't save or play audio. Camera access is requested when starting a recording with the camera enabled. System audio, cursor visibility, click highlights, 30/60 fps, and a three-second countdown are configurable.
4. Start recording. The app window hides; a movable floating control and menu-bar item let you stop. Recodile’s windows are excluded from display capture.
5. Stop to open the native video preview. Trim the beginning/end, choose a background, or toggle the camera overlay.
6. Export an MP4 at original size or 1080p. Export has progress/cancellation and preserves an existing destination until the new file is complete.

**⌘⇧R** starts/stops while Recodile is focused. **⌘E** exports; **⌘O** imports a video. The floating control and menu bar work while other apps are focused. The shortcut is not registered globally.

### Compact recorder

Click **Compact** in the toolbar, or press **⌘⇧M**, to switch to a movable floating bar without a preview. The bar includes display/window/area selection, microphone and camera menus, system audio, recording options, and Record. The expand button returns to the full recorder with the same capture settings.

Stopping a recording opens the full preview/editor. **New recording** returns to the mode you last chose, and that preference is remembered across launches. Area selection and countdown cancellation also return to the bar when recording in compact mode.

### Expanded recorder

The native toolbar contains Recordings, Compact, and Record. Capture-source and device controls sit above the preview; frame rate, cursor/click effects, and countdown live in **Recording Options**. The current options are summarized beneath the preview. The editor retains an appearance/export inspector, with Export in the toolbar.

The source preview refreshes approximately once per second while the expanded recorder is visible. Preview and microphone monitoring stop when the UI is hidden, compact, or recording. Permission, loading, missing-source, missing-area, and preview-failure states have distinct messages. A preview-only failure can still permit recording, while a disconnected source disables Record and never silently selects another source. Window capture requires an explicit window selection.

### Menu bar and window controls

Recodile stays in the menu bar whether its windows are visible or hidden. The **×** buttons in the compact bar and recording controls hide the UI. The native red window-close button hides the expanded window and retains the current preview/edit state. Hiding controls does not stop recording or exporting.

Use the Bite Window menu-bar icon to show the recorder/preview, choose full or compact mode, start or stop recording, cancel a countdown/export, open recent recordings, import a video, or quit. Clicking the Dock icon also restores the appropriate UI. **Quit Recodile** exits the app; closing a window does not.

**⌘⇧T** opens the menu-bar menu while Recodile is active. Its icon turns red while recording.

### App icons

`Resources/AppIcon.icns` supplies the Finder/Dock icon, and `Resources/BiteWindow.png` supplies the in-app marks and monochrome menu-bar template. Both the Xcode project and build script bundle these files directly.

## Storage and architecture

Finalized takes are retained in `~/Library/Application Support/Recodile/Recordings/<UUID>/` and can be reopened from **Recordings**. Each contains `screen.mp4`, optional `camera.mov`, and a `recording.json` manifest. Import copies the original video into the library. Export never modifies these source files. Incomplete source files are retained if capture fails, but are not listed as completed recordings.

- `Sources/Recodile/Capture`: source discovery, region selection, ScreenCaptureKit recording, and independent camera capture. Video is capped to a 3840-pixel longest edge with even dimensions.
- `Sources/Recodile/AppModel.swift`: permissions and record/preview/export state transitions.
- `Sources/Recodile/Views`: SwiftUI setup/editor and AppKit video playback.
- `Sources/RecodileCore`: recording library, coordinate conversion, shared preview/export composition, trimming, and safe export replacement.

Camera and screen capture clocks are converted to the host clock to align separate source tracks. Preview and export use the same AVFoundation composition. Native `SCRecordingOutput` mixes microphone and system audio into the screen file on the supported macOS baseline; independent audio editing is a future extension.

## Verification

```sh
./scripts/test.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project Recodile.xcodeproj -scheme Recodile \
  -configuration Debug -destination 'platform=macOS' build
```

Tests cover Retina dimensions, region coordinates, library relocation, invalid trim ranges, camera alignment/removal, audio preservation, decoded export pixels, export duration, and safe destination replacement. Small generated media fixtures are included; FFmpeg is not needed to build or test.

For manual capture QA, `scripts/CaptureCheck.swift` provides a separate animated window. Verify display/window/area recording, a static screen, microphone plus system audio, camera, permission denial, countdown cancellation, repeated takes, and export cancellation. Hardware and privacy permissions require a real signed app session.

## Current scope

This is a working first scaffold. It does not yet include automatic zooms, cursor smoothing, a multi-clip timeline, pause/resume, independent audio mixing, crash recovery, device mockups, or sharing/upload. Cursor/click effects are baked into screen capture; camera placement is currently fixed at bottom-right. Background framing and trim changes are session-local; reopening a take starts from the original footage.

Development builds use ad-hoc signing. Distribution still needs a stable Developer ID identity, hardened runtime validation, notarization, and packaging. Xcode and script builds may appear as distinct permission requests if their signing requirements differ.

## License

[MIT](LICENSE).
