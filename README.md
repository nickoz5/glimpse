# Glimpse

### A small menu bar app for checking your camera before a video call.

![Platform: macOS 26+](https://img.shields.io/badge/platform-macOS%2026%2B-black) ![Status: early project](https://img.shields.io/badge/status-early%20project-6b7280) ![Stack: Xcode + Swift](https://img.shields.io/badge/stack-XCode%20%2B%20Swift-0f766e)

[Why Glimpse?](#why-glimpse) · [Building](#building) · [Architecture](#architecture) · [Testing](#testing)

![Glimpse hero image showing a pre-call camera setup with lighting, framing, and camera readiness cues](docs/images/glimpse.png)

Glimpse is a native macOS camera preview utility for people who want a fast pre-call check without opening Zoom, Meet, or Teams first. It lives in the menu bar and gives you a quick way to confirm that your camera is working, your face is framed well, and your lighting looks right before you go on screen.

Use Glimpse to:

- make sure the camera is actually available before the call starts
- check framing, angle, and eye line
- catch bad lighting or awkward background composition early
- open a lightweight preview without launching a full meeting app
- toggle between mirrored and unmirrored camera previews from the menu bar
- record a short test clip of your camera and microphone and play it back

## Why Glimpse?

Most video call apps only show you what you look like after you are already in their flow. Glimpse is built for the few seconds before that moment.

Open it from the menu bar, sanity-check your setup, then close it and join the call.

## Requirements

- macOS 26.0 or newer
- Xcode 26 / Swift 6 toolchain (to build)

## Building

Glimpse is a Swift Package built via `make`. The executable target is wrapped
in an `.app` bundle so macOS applies the camera-usage description and
menu-bar-only (`LSUIElement`) behaviour.

```sh
make            # build and assemble .build/Glimpse.app (release)
make install    # build and install to ~/Applications
make run        # build the bundle and launch it
make test       # run the unit tests
make clean      # remove build artifacts
make help       # list all targets
```

Set `INSTALL_DIR` to install elsewhere, such as
`make install INSTALL_DIR=/Applications` for a system-wide installation.

Use `CONFIG=debug` for a debug build (e.g. `make CONFIG=debug`). For quick
iteration you can also call SwiftPM directly with `swift build` / `swift test`,
and open the package in Xcode with `xed .` (or `open Package.swift`).

> The first time you open the preview, macOS will ask for camera permission.
> Grant it under **System Settings › Privacy & Security › Camera** if you miss
> the prompt.

## Test recording

The round button in the preview's bottom-right corner records a short test
clip so you can hear your microphone and see how your camera records:

1. Press the record button. A 3-2-1 countdown appears in the middle of the
   preview, then recording starts and the button becomes a stop button.
2. Press stop (recordings also stop automatically after 60 seconds).
3. The clip opens in the preview, paused on its first frame, with a playback
   bar: play/pause (or the space bar), a slider to rewind, skip or drag to any
   point, and a stop button. Playback pauses at the end rather than closing,
   so you can replay it.
4. Press the playback bar's stop button to end the review.

Recordings are written to a private temporary folder and are deleted as soon
as you stop the review. Closing the window or switching cameras
abandons a recording and deletes it, and the folder is cleared on launch and
quit as a safety net.

The microphone is set up together with the camera when the preview opens
(adding it later would make the preview go blank for a moment), so macOS shows
the microphone indicator while the preview is open. It is released when the
preview is closed. macOS asks for microphone permission the first time you
open the preview; the preview works without it, and you can grant it later
under **System Settings › Privacy & Security › Microphone**.

## Architecture

The code follows the module layout described in `AGENTS.md`:

```
Sources/Glimpse/
├── App/        Application lifecycle (NSApplication bootstrap, AppDelegate)
├── MenuBar/    Status item + native configuration menu
├── Camera/     CameraManager, device discovery, permissions, preview layer,
│               test-recording flow (TestRecording)
├── Windows/    Floating preview panel, positioning, persistence
├── Settings/   UserDefaults-backed preferences, launch-at-login
└── Views/      SwiftUI preview content and error views
```

Design notes:

- **Business logic stays out of views.** Camera state lives in `CameraManager`;
  views simply render it.
- **Camera logic is isolated** inside `CameraManager`, behind a mockable
  `CameraDiscovering` protocol.
- **The test-recording flow is a state machine** (`TestRecording`) that talks
  to `CameraManager` through the mockable `TestRecorderBackend` protocol.
- **AppKit is used only where SwiftUI can't reach** — distinguishing left/right
  clicks on the status item, hosting the live `AVCaptureVideoPreviewLayer`, and
  driving a free-floating, draggable, resizable panel.
- **Geometry and persistence are pure and tested** (`PreviewPositioner`,
  `Preferences`, `CameraSelection`).

## Testing

Unit tests cover the deterministic logic — preferences round-tripping and
validation, window positioning and clamping, camera selection rules (with a
mock discovery source), the test-recording flow (with a fake recorder), and
error presentation:

```sh
swift test
```

The following are verified manually, as they depend on hardware and system
services:

- Camera permission prompt and denial handling
- Switching between cameras
- Menu bar left/right-click behaviour
- Camera mirror toggle
- Test recording: microphone prompt, countdown, playback with sound,
  play/pause, scrubbing, and that `$TMPDIR/GlimpseTest` is empty after stop
- Launch at login
- Window positioning beneath the icon
- Drag and resize, with frame persistence
- Multiple-monitor placement
