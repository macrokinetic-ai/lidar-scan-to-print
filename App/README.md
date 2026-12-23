# ScanToPrint - the iPhone / iPad app

Status (23 Dec 2026): **source written, NOT compiled, NOT run.** Nothing here
has been seen working. The Mac this was written on has Xcode 27.3 installed
but its licence was never accepted (that needs an admin password), so the
Simulator and device builds below have never run. Every Swift file passes a
syntax parse (`swiftc -parse`), which catches typos, not type errors.

## What it is

SwiftUI, iOS 17+, iPhone and iPad. Guided scan in 3 passes
(ObjectCaptureSession), the honest "Enough to print / Not yet" answer screen
(shared checks from ScanToPrintCore - the same maths the Mac helper runs),
size entry (type the longest side; the scan's own guess shown beside it),
project list, skins A/B/C, and a Print button that sends the project to the
Mac helper over the home network (pairing by a code shown on the Mac; the
token lives in the Keychain; no open port without pairing).

In the **Simulator** there is no camera and Object Capture does not run:
the scan screen offers the MADE (synthetic) Blender picture sets instead
(copy a set folder, e.g. `pony-good`, into the app's `Documents/TestSets/`).
They prove the pipeline, never a real scan's accuracy.

## Build it (once the Xcode licence is accepted)

```sh
sudo xcodebuild -license accept   # one time, needs the admin password

# Simulator (iPhone):
cd App
xcodebuild -project ScanToPrint.xcodeproj -scheme ScanToPrint \
  -destination 'platform=iOS Simulator,name=iPhone 16' build

# Simulator (iPad):
xcodebuild -project ScanToPrint.xcodeproj -scheme ScanToPrint \
  -destination 'platform=iOS Simulator,name=iPad Pro 11-inch (M4)' build
# (list what simulators exist: xcrun simctl list devices available)

# Device build check (no signing, compiles for a real arm64 iPhone):
xcodebuild -project ScanToPrint.xcodeproj -scheme ScanToPrint \
  -destination 'generic/platform=iOS' build \
  CODE_SIGNING_ALLOWED=NO
```

## Putting it on the real iPhone 13 Pro (Benny's clicks)

Nothing here signs in anywhere; these steps need Benny's own Apple account,
done by him in Xcode:

1. Open `App/ScanToPrint.xcodeproj` in Xcode.
2. Xcode menu > Settings > Accounts > "+" > sign in with the Apple ID.
3. Click the blue ScanToPrint project icon > TARGETS ScanToPrint >
   Signing & Capabilities > tick "Automatically manage signing" >
   Team: pick the personal team.
4. Plug in the iPhone 13 Pro, unlock it, tap "Trust This Computer".
5. Top bar: choose the iPhone as the run destination, press the Play button.
6. First run only, on the phone: Settings > General > VPN & Device
   Management > tap the developer certificate > Trust.
7. On a free (non-paid) Apple account the app signs for 7 days at a time;
   rebuild from Xcode when it expires.

## Files

| Folder | What |
|---|---|
| `ScanToPrint/ScanToPrintApp.swift` | entry point |
| `ScanToPrint/AppModel.swift` | app state; skin loading with the 4.5:1 contrast gate and fallback to A |
| `ScanToPrint/Models/ScanProject.swift` | one scan = one folder; images + state.json kept forever |
| `ScanToPrint/Scanning/` | ObjectCaptureSession 3-pass flow, one big instruction at a time; Simulator fallback; capture stats (blur/light measured on the saved images) |
| `ScanToPrint/Answer/` | quick on-phone model (.reduced) + the shared mesh checks; the answer screen |
| `ScanToPrint/Projects/` | project list, size entry |
| `ScanToPrint/PrintFlow/` | pairing + send to the Mac helper (Keychain token; Bonjour) |
| `ScanToPrint/Skins/` | skin picker with three real previews |
| `../Skins/*.json` | the skins themselves (shared with the repo root; one JSON file each, no code) |

The red (open edge) and amber (closed-by-the-app) colours are fixed in code
(`LoadedSkin.openEdgeRed` / `.closedByToolAmber`), not part of any skin:
they carry meaning.

Known Apple fault, handled: Object Capture fails on iPhone 17 Pro with
iOS 26.x. The scan screen catches session failure and says so instead of
crashing (works on iPhone 13 Pro / iPad Pro).
