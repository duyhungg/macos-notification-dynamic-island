# DynamicNoti — Native Dynamic Island for macOS

**DynamicNoti** brings iPhone's Dynamic Island experience to macOS, built 100% natively in **Swift 6, SwiftUI, and AppKit** — optimized for Apple Silicon, 120Hz ProMotion animations, and ultra-low idle resource usage.

## Features

- **Hardware-Matched Notch & Floating Pill:** Automatically measures your MacBook's physical notch (`NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`) with smooth Apple-style concave top ears, and adapts to a sleek floating pill on non-notch/external displays.
- **Zero Focus Stealing & Click-Through:** Built on a borderless `.nonactivatingPanel` `NSPanel` above the Menu Bar with dynamic `hitTest(_:)` passthrough so clicks outside the pill reach the Menu Bar and apps beneath uninterrupted.
- **Hardware HUDs (Event-Driven, Zero Polling):**
  - **CoreAudio Volume & Mute HUD** + live **Audio Output Switcher**
  - **Active Microphone Orange Indicator** (detects when any app activates the mic)
  - **IOKit Battery & MagSafe HUD** (charging, full charge, low-power thresholds)
  - **IOBluetooth / AirPods Connect Banner** with battery level detection
- **Now Playing Media Deck:** Works with **Apple Music**, **Spotify**, and **YouTube / YouTube Music in web browsers** (Google Chrome, Safari, Arc, Brave, Microsoft Edge, Vivaldi, Opera) plus universal system media controls — featuring automatic YouTube HD thumbnail artwork, dominant-color glow, animated equalizer bars, and an interactive scrubber *(enable "Allow JavaScript from Apple Events" in your browser's Developer menu for live YouTube timeline scrubbing)*.
- **Mac-Native Productivity Superpowers:**
  - **Live Timer, Pomodoro & Stopwatch** with compact notch countdown
  - **File Drop Shelf & AirDrop:** Drag any file to the notch to stash temporarily, drag back out into any app, or 1-click AirDrop
  - **Clipboard History:** the last 100 copies (20 images), searchable without Vietnamese marks, pasted straight into the app you are typing in
  - **Copy Text from Images:** one click on a screenshot, a shelf image or a copied image; reads Vietnamese and English on the Mac itself
  - **Verification Codes:** two-step codes imported from Google Authenticator’s export QR codes, from website QR codes or by key. Calculated offline, encrypted with a Secure Enclave key that needs Touch ID or your password, and locked again after 5 minutes
  - **Upcoming Calendar Meetings (`EventKit`)** with automatic Google Meet / Zoom / Teams / Webex Join links
  - **On-Demand Camera Mirror (`AVFoundation`)** that immediately shuts off the camera LED when closed
- **Fullscreen Auto-Hide:** Automatically hides during fullscreen videos/apps.
- **Developer URL Scheme / CLI Live Activity API (`dynamicnoti://`)**

## Quick Start

Requires macOS 14+ and Swift Command Line Tools (no Xcode installation required).

```bash
# Run unit tests
swift test

# Build, package, ad-hoc sign, and launch DynamicNoti.app
./scripts/run.sh release
```

The packaged application is output to `build/DynamicNoti.app` (you can copy it to `/Applications`).

### Shortcuts & Interaction

- **Hover** over the notch / floating pill (default `180ms` dwell) or **click** to expand
- **`⌥ + Space`**: Global toggle expand / collapse from any app
- **`⌥ + V`**: Paste from clipboard history — `↑` `↓` and `Return`, or `1`–`9`; type to search (needs Accessibility; change it in Settings)
- **`⌥ + A`**: Type a verification code into the app you are using, after Touch ID (needs Accessibility; change it in Settings)
- **`Esc`**: Collapse pinned island
- **Drag files** near the top-center notch to open the File Shelf drop zone

## Developer Live Activity API

Push custom notifications, build progress, or timers into the Dynamic Island from shell scripts, CI, or AI agents:

```bash
# Show a toast HUD banner
open "dynamicnoti://notify?title=Build%20Passed&subtitle=All%20tests%20green&icon=checkmark.circle.fill&color=34C759"

# Show/update a Live Activity with progress ring
open "dynamicnoti://activity?id=deploy&title=Deploying&progress=0.75&icon=hammer.fill&ttl=30"

# Clicking the banner opens the app with this bundle identifier, if it is running
open "dynamicnoti://notify?title=Done&app=com.microsoft.VSCode"

# Dismiss a Live Activity
open "dynamicnoti://dismiss?id=deploy"

# Start a 25-minute Focus timer
open "dynamicnoti://timer?minutes=25&label=Deep%20Work"
```
### Claude Code

The app bundle contains `claude-notify.sh`, a [Claude Code hook](https://code.claude.com/docs/en/hooks) that shows a banner when Claude finishes or needs an answer. Add it to `~/.claude/settings.json` under `Stop`, and under `Notification` with the matcher `permission_prompt|elicitation_dialog`.

# macos-notification-dynamic-island
