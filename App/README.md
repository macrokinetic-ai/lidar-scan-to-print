# ScanToPrint - the iPhone / iPad app

Status (23 Dec 2026, job 2): **compiles and runs in the Simulator.**
- Builds clean (0 errors, 0 warnings of ours) for the iPhone Simulator,
  the iPad Simulator, and a generic arm64 iPhone (unsigned device build).
- Run in both Simulators with the synthetic sets; screenshots of every
  screen in skins A/B/C are in the job-2 report. The first Simulator run
  caught a real bug (the blur floor marked every sharp picture blurred);
  fixed with measured numbers.
- Runs on a real iPhone 13 Pro. A full scan on 24 Dec 2026 finished all three
  circles in one go: 93 pictures in 6.5 minutes, with the phone's light on
  during the scan and the live percentage within 9 points of the estimate from
  the real camera places.

## What it is

SwiftUI, iOS 17+, iPhone and iPad, English and Traditional Chinese. One path:
guide, size, three circles around one object (standing, on one side, on its
other side; from higher up when it cannot lie down), answer. The screen shows the circle, how much of it is done, and one thing to
do; pause at any time. The percentage is our own estimate from the phone's
motion sensors and the pictures taken (Apple gives no number); where the
camera stood, read from each saved picture, replaces the estimate. On the 90
solved pictures of the first scan the estimated direction was a median 3.6
degrees off. Then the honest "Enough to print / Not yet" answer screen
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

## Put it on your own iPhone

You need a Mac with Xcode, a cable, and an iPhone or iPad Pro **with LiDAR**,
iOS 17 or later. A free Apple account is enough.

1. Download this repository and open `App/ScanToPrint.xcodeproj` in Xcode.
2. Xcode > Settings > Accounts: add your Apple account.
3. Click the blue ScanToPrint icon > target ScanToPrint > Signing &
   Capabilities. Pick your own team, and change **Bundle Identifier** to
   something of your own, for example `com.yourname.scantoprint`. With ours,
   Apple refuses to sign it for you.
4. Plug in the phone, unlock it, tap "Trust This Computer".
5. On the phone: Settings > Privacy & Security > Developer Mode > on, and
   restart. (The row only appears after step 4.)
6. In Xcode, choose your phone at the top and press the Play button.
7. The first time, on the phone: Settings > General > VPN & Device
   Management > your account > Trust.

With a free account the app works for 7 days. Press Play in Xcode again after
that; your scans stay on the phone. Do not delete the app, or they go too.

Print the scan sheet, [`docs/scan-sheet-A4.pdf`](../docs/scan-sheet-A4.pdf),
on A4 at 100% and measure its 100 mm line. The app explains the rest.

The phone alone makes a quick model. The fine, checked STL and 3MF are made
on a Mac with `scan2print`, see "The Swift side" in the main README.

## Files

| Folder | What |
|---|---|
| `ScanToPrint/ScanToPrintApp.swift` | entry point |
| `ScanToPrint/AppModel.swift` | app state; skin loading with the 4.5:1 contrast gate and fallback to A |
| `ScanToPrint/Models/ScanProject.swift` | one scan = one folder; images + state.json kept forever; every capture session writes to its own new folder first |
| `ScanToPrint/Scanning/` | `ScanDriver` runs ObjectCaptureSession, `ScanHUD` shows it; `PhoneSensors` (direction, light); Simulator fallback; capture stats (blur/light measured on the saved images) |
| `ScanToPrint/Answer/` | quick on-phone model (.reduced) + the shared mesh checks; the answer screen |
| `ScanToPrint/Projects/` | project list, size entry |
| `ScanToPrint/PrintFlow/` | pairing + send to the Mac helper (Keychain token; Bonjour) |
| `ScanToPrint/Skins/` | skin picker with three real previews |
| `ScanToPrint/Resources/` | every text of the app, in String Catalogs |
| `../Skins/*.json` | the skins themselves (shared with the repo root; one JSON file each, no code) |

### Add a language

Add it to both files in `ScanToPrint/Resources/` (Xcode's String Catalog
editor) and to the project's Localizations. The language list in the app reads
what the app contains. `swift run selftest` fails while any text is missing.

### What a scan writes down

Each session writes `Logs/scan-00N.jsonl` in its project folder on the phone:
buttons, messages shown, circles, brightness, direction, and the estimate next
to the real places. `circles.json` holds the circle of every picture. It is never sent
anywhere by itself.

The red (open edge) and amber (closed-by-the-app) colours are fixed in code
(`LoadedSkin.openEdgeRed` / `.closedByToolAmber`), not part of any skin:
they carry meaning.

Known Apple fault, handled: Object Capture fails on iPhone 17 Pro with
iOS 26.x. The scan screen catches session failure and says so instead of
crashing (works on iPhone 13 Pro / iPad Pro).
