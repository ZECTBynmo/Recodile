<img src="docs/images/icon.png" alt="Recodile app icon" width="96" height="96">

# Recodile

A native macOS recorder built with Swift, SwiftUI, AppKit, ScreenCaptureKit, and AVFoundation. No third-party runtime dependencies.

[Download for macOS](https://github.com/ZECTBynmo/Recodile/releases/latest/download/Recodile-macOS-universal.dmg) · [Installation](#download) · [Release notes](https://github.com/ZECTBynmo/Recodile/releases/latest)

![Recodile’s expanded recorder with window capture, camera and microphone selectors, system audio, and a live source preview](docs/images/recorder.jpg)

*Choose a display, window, or area, check the preview, and record. Screenshots use sample footage and synthetic audio.*

## Download

**[Download Recodile for macOS](https://github.com/ZECTBynmo/Recodile/releases/latest/download/Recodile-macOS-universal.dmg)** — macOS 15+, Apple silicon and Intel. No Xcode required.

Open the DMG and drag **Recodile** to **Applications**. A ZIP and SHA-256 checksums are also available on the [releases page](https://github.com/ZECTBynmo/Recodile/releases/latest).

The app is currently ad-hoc signed and **not notarized by Apple**. If macOS blocks the first launch, attempt to open Recodile, then use **System Settings → Privacy & Security → Open Anyway**. See [Apple's instructions](https://support.apple.com/en-us/102445). Allow **Screen & System Audio Recording** when prompted; microphone and camera permissions are optional.

## Build from source

Requires macOS 15+ and Xcode 26+ with its command-line tools installed. The scripts use `/Applications/Xcode.app` without changing your global `xcode-select` setting. Set `DEVELOPER_DIR` if Xcode is elsewhere.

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
5. Stop to open the multitrack editor. Edit the screen recording, microphone, system audio, and any imported audio independently. Choose a background or toggle the camera overlay.
6. Export an MP4 at original size or 1080p. Export has progress/cancellation and preserves an existing destination until the new file is complete.

**⌘⇧R** starts/stops while Recodile is focused. **⌘E** exports; **⌘O** imports a video. The floating control and menu bar work while other apps are focused. The shortcut is not registered globally.

### Compact recorder

![Recodile’s compact floating bar with capture source, microphone, camera, system audio, options, expand, and Record controls](docs/images/compact.jpg)

Click **Compact** in the toolbar, or press **⌘⇧M**, to switch to a movable floating bar without a preview. The bar includes display/window/area selection, microphone and camera menus, system audio, recording options, and Record. The expand button returns to the full recorder with the same capture settings.

Stopping a recording opens the full preview/editor. **New recording** returns to the mode you last chose, and that preference is remembered across launches. Area selection and countdown cancellation also return to the bar when recording in compact mode.

### Expanded recorder

The native toolbar contains Recordings, Compact, and Record. Capture-source and device controls sit above the preview; frame rate, cursor/click effects, and countdown live in **Recording Options**. The current options are summarized beneath the preview. The editor retains an appearance/export inspector, with Export in the toolbar.

The source preview is a snapshot refreshed when the expanded recorder opens, when you choose a source, or when you click **Refresh**. Snapshot requests are serialized and finish before recording starts, avoiding repeated creation of system window-sharing contexts. Microphone monitoring stops when the UI is hidden, compact, or recording. Permission, loading, missing-source, missing-area, and preview-failure states have distinct messages. A preview-only failure can still permit recording, while a disconnected source disables Record and never silently selects another source. Window capture requires an explicit window selection.

Closing the window being captured automatically stops the take, finalizes the screen video and enabled audio/camera tracks, and opens the saved recording in the editor. Minimizing the captured window does not end the take. Closing Recodile's own controls still only hides its UI.

### Video appearance

In the editor, choose **Video → Appearance**. Pick a solid color, one of three gradients (Sunrise, Ocean, Dusk), a built-in wallpaper (Dunes or Aurora), or **Choose Image…** to use your own PNG, JPEG, HEIC, or TIFF. Custom images are copied into the recording folder, so moving or deleting the original image won't break a saved edit. Wallpapers fill the canvas without distortion, cropping from the center when needed.

Adjust **Padding**, **Corners**, and **Shadow** to frame the recording. Padding is a percentage of the source's shorter edge; corner size scales with export resolution. **None** keeps the video unframed. Preview and export use the same compositor, including rounded camera overlays. Changes save automatically and support undo/redo; **Reset framing** restores the default frame without changing the background.

Existing version-1 edit projects retain their original framing. Editing upgrades the project to version 2, which requires a build with appearance support to reopen; the original media stays untouched.

### Timeline editor

![Recodile’s editor with video thumbnails, separate microphone and system audio waveforms, playback controls, timeline zoom, and audio gain and fade settings](docs/images/editor.jpg)

*Trim and arrange video and audio independently, then export the finished edit.*

- Video clips show actual captured frames, decoded on demand for the visible range and retained in a bounded memory cache. Click a clip to select and seek; drag to move it; drag either edge to trim. Trims stop at media boundaries, neighboring clips, and a one-frame minimum. The ruler's scale stays stable during edits; **Fit** reframes the edited duration.
- Playback controls and the full-recording scrubber remain visible below the preview. **Space** plays/pauses; **← / →** step one frame; **Shift + ← / →** step one second. Start/end buttons, preview mute, and playback speed controls are always available. Preview mute/speed do not affect export.
- The timeline ruler stays pinned when tracks scroll. Use **+ / −**, the zoom slider, or pinch to zoom; **Fit** (**⌘0**) shows the full edit, **Selection** (**⌘2**) frames the selected clip, and **Playhead** (**⌘J**) centers the playhead. Pan using the overview strip, left/right buttons, horizontal scrolling, Shift-scroll, or the hand tool (**H**; **V** returns to clip selection). Option-scroll zooms around the pointer. **Follow** keeps playback visible. Drag the divider above the timeline to resize it.
- **⌘B** splits the selected clip; **⌘⇧B** splits every track at the playhead. Delete removes a selected clip and leaves a gap. **Cut Range** removes an interval from every track and closes the gap, keeping the camera aligned with the video. Shift-drag the ruler to mark a cut range.
- The inspector separates **Clip** timing/mix settings from **Video** appearance/export settings. Pending clip edits keep **Apply Changes / Revert** visible; Return applies a numeric edit. The toolbar's inspector button gives the preview more room.
- Audio tracks have decoded waveforms, independent mute/solo and volume controls. Audio clips have gain and fade-in/out controls. **Add Audio…** (**⌘⇧A**) copies a music or audio file into the recording and inserts it on its own track at the playhead.
- **⌘Z / ⌘⇧Z** undo/redo edits in the current session. Valid edits, appearance, and mix settings are saved atomically to the recording and restored when reopened. Source media is never rewritten.
- Preview and export use the same composition and audio mix. Gaps show the selected background; audio extending beyond the final video clip is retained in the export.

Older recordings with mixed audio expose that existing mix as a single editable audio track. Separate microphone and system tracks are available for new captures; an already mixed recording cannot be separated into its original inputs.

### Menu bar and window controls

Recodile stays in the menu bar whether its windows are visible or hidden. The **×** buttons in the compact bar and recording controls hide the UI. The native red window-close button hides the expanded window and retains the current preview/edit state. Hiding controls does not stop recording or exporting.

Use the Bite Window menu-bar icon to show the recorder/preview, choose full or compact mode, start or stop recording, cancel a countdown/export, open recent recordings, import a video, or quit. Clicking the Dock icon also restores the appropriate UI. **Quit Recodile** exits the app; closing a window does not.

**⌘⇧T** opens the menu-bar menu while Recodile is active. Its icon turns red while recording.

### App icons

`Resources/AppIcon.icns` supplies the Finder/Dock icon. `Resources/BiteWindow.png` is the full-color artwork; the body and eye layers keep its red eye intact when the app and menu bar adapt to light/dark appearances. Both the Xcode project and build script bundle these assets directly.

After changing the artwork, run `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swift scripts/GenerateIcons.swift` from the repository root to regenerate the icon sizes, appearance layers, and README icon.

## Storage and architecture

Finalized takes are retained in `~/Library/Application Support/Recodile/Recordings/<UUID>/` and can be reopened from **Recordings**. Each contains `screen.mp4`, optional `camera.mov`, optional `microphone.m4a` and `system-audio.m4a`, and a `recording.json` manifest. `edits.json` holds the versioned timeline, mix, and appearance settings; imported audio is copied alongside the source files. Paths in the edit project are relative to the recording folder. Export never modifies these source files. Incomplete source files are retained if capture fails, but are not listed as completed recordings.

- `Sources/Recodile/Capture`: source discovery, region selection, ScreenCaptureKit recording, and independent camera capture. Video is capped to a 3840-pixel longest edge with even dimensions.
- `Sources/Recodile/AppModel.swift`: permissions and record/preview/export state transitions; `EditorModel.swift` handles project editing, undo/redo, playback, and waveform loading.
- `Sources/Recodile/Views`: SwiftUI setup/editor and AppKit video playback.
- `Sources/RecodileCore`: recording library, timeline validation and editing, audio writers and waveforms, shared preview/export composition, and safe export replacement.

Camera, screen, and audio capture clocks are converted to the host clock to align separate source tracks. ScreenCaptureKit supplies video only. A private Core Audio process tap captures system audio from other apps; separate AVFoundation sessions capture microphone and camera input. Audio is always disabled on the ScreenCaptureKit stream, keeping audio shutdown independent of source-window destruction. Recodile owns the AVAssetWriter instances that produce H.264 `screen.mp4` and independent AAC audio files. Finalization does not depend on the capture service remaining connected after a window closes. A failed audio writer reports a warning while preserving the other tracks. Preview and export use the same AVFoundation composition and audio mix; exported MP4s include the mixed audio.

## Verification

```sh
./scripts/test.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project Recodile.xcodeproj -scheme Recodile \
  -configuration Debug -destination 'platform=macOS' build
```

Tests cover audio-buffer ownership and encoding, video-only stream configuration, preview serialization, capture-stop races, local video finalization after transport failure, static-frame duration, writer failures, Retina dimensions, region coordinates, library relocation, legacy manifests, project validation/persistence, timeline splits and ripple cuts, fade preservation, independent audio encoding and offsets, waveforms, decoded export gain/mute/solo and timing, video gaps, camera alignment, export duration, and safe destination replacement. Small generated media fixtures are included; FFmpeg is not needed to build or test.

For manual capture QA, `scripts/CaptureCheck.swift` provides a separate animated window with an optional two-second test tone. Verify display/window/area recording, a static screen, microphone plus system audio, camera, permission denial, countdown cancellation, repeated takes, and export cancellation. During window capture, minimize/restore the source, then close it or quit its app: recording should stop, appear in Recordings, reopen in the editor with each enabled audio track, and export a playable MP4. Hardware and privacy permissions require a real signed app session.

## Current scope

The editor supports one screen-video lane with multiple clips and independent audio lanes. It does not yet include multiple imported video sources, transitions, automatic zooms, cursor smoothing, capture pause/resume, crash recovery, device mockups, or sharing/upload. Cursor/click effects are baked into screen capture; camera placement is currently fixed at bottom-right. Undo history is session-local; saved timeline edits persist across launches.

Development and public builds currently use ad-hoc signing. Downloadable releases include universal DMG/ZIP packages; Developer ID signing and notarization remain to be configured. See [Releasing Recodile](docs/RELEASING.md) for the release process. Xcode and script builds may appear as distinct permission requests if their signing requirements differ.

## License

[MIT](LICENSE).
