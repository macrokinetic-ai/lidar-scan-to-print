# ScanToPrint - the iPhone / iPad app

Status (23 Dec 2026, job 2): **compiles and runs in the Simulator.**
- Builds clean (0 errors, 0 warnings of ours) for the iPhone Simulator,
  the iPad Simulator, and a generic arm64 iPhone (unsigned device build).
- Run in both Simulators with the synthetic sets; screenshots of every
  screen in skins A/B/C are in the job-2 report. The first Simulator run
  caught a real bug (the blur floor marked every sharp picture blurred);
  fixed with measured numbers.
- Runs on a real iPhone 13 Pro. The first real scan (24 Dec 2026) gave 93
  pictures but no finished circle; the scan flow was rebuilt after it. The new
  flow has only been seen in the Simulator so far. Not yet proven on a phone:
  the phone's light during a scan, our own shutter, moving on before Apple's
  dial is full, the live progress from the real camera places, and the circles
  with the object on its side joining the same model.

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

## Putting it on the real iPhone 13 Pro (Benny's clicks)

Nothing here signs in anywhere; these steps need Benny's own Apple account,
done by him in Xcode:

1. Open `App/ScanToPrint.xcodeproj` in Xcode.
2. Xcode menu > Settings > Accounts > "+" > sign in with the Apple ID.
3. Click the blue ScanToPrint project icon > TARGETS ScanToPrint >
   Signing & Capabilities > tick "Automatically manage signing" >
   Team: pick the personal team.
4. Plug in the iPhone 13 Pro, unlock it, tap "Trust This Computer".
5. On the iPhone, turn on Developer Mode: Settings > Privacy & Security >
   Developer Mode > on > Restart. After the restart, unlock it, tap Enable
   and enter the passcode. (The row only appears after the phone has been
   paired with the Mac, step 4.)
6. Top bar: choose the iPhone as the run destination, press the Play button.
7. First run only, on the phone: Settings > General > VPN & Device
   Management > tap the developer certificate > Trust.
8. On a free (non-paid) Apple account the app signs for 7 days at a time;
   rebuild from Xcode when it expires.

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
