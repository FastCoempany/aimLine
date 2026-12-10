# AimLine

An iPhone app that watches the brick-breaker ball game while you play and shows the best shot in a floating Picture-in-Picture window.

## How it works

- **Screen reader (broadcast extension).** When you start a screen broadcast to AimLine, iOS sends it the screen frames. It finds the 8-column board, the square and triangle blocks, the +ball pickups and the resting ball on the floor. It reads the block numbers with Apple's on-device text recognition. Nothing leaves the phone.
- **Solver.** For every aim angle from 10° to 170° in 0.5° steps it simulates the volley bouncing off walls and blocks, then picks the angle that clears the most blocks (lowest rows count extra), deals the most hits and collects +ball pickups. Angles whose neighbours also score well are preferred, so a slightly-off aim still works.
- **Floating window (main app).** The extension sends the finished picture to the app over the phone's own loopback address. The app shows it in a Picture-in-Picture window that stays above the game.

## Build

GitHub Actions builds an unsigned `AimLine.ipa` on a free macOS runner on every push (`.github/workflows/build.yml`). The `test-solver` job runs the detector and solver on the screenshots in `TestBoards/` and uploads annotated images.

## Install (Windows, free Apple ID)

1. Download `AimLine.ipa` from the latest release.
2. Install it with AltStore (AltServer for Windows) or Sideloadly using your Apple ID.
3. On the iPhone: Settings → Privacy & Security → Developer Mode → on (phone restarts). Then Settings → General → VPN & Device Management → trust your Apple ID.
4. Apps installed with a free Apple ID expire after 7 days. AltStore renews them over Wi-Fi while AltServer is running on the PC.

## Folders

- `Shared/` detector, number reader and solver (no UIKit, also compiled for the macOS check tool)
- `Broadcast/` the screen broadcast extension and overlay drawing
- `App/` the main app with the Picture-in-Picture window
- `Tools/SolverCLI/` command-line check used in CI
- `Tools/prototype/` the Python prototype the Swift code was ported from
- `TestBoards/` screenshots used for checks
