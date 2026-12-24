# lidar-scan-to-print

**Scan to Print: turn a real object into a 3D-printable model with an iPhone.**
Walk around the object three times. The phone guides you, a Mac builds the
model in real millimetres, and the app tells you plainly whether it is good
enough to print.

Free and open source ([MIT](#licence); the older Blender script is GPL).
English and Traditional Chinese. An early version: we
are looking for people to try it.

![A toy pony: the original design above, the iPhone scan below. The scan is recognisable, with a rough surface and one damaged back leg](design/scan-vs-design.png)

*Our first full scan, a glossy 8 cm pony, next to its original design. Shiny
things are hard: it is recognisable, but still rough.*

<!-- LATER: a matt object | its scan | its print, side by side. -->
<!-- PLACE FOR THE FILM: 30 seconds, object -> scan -> model -> print.
     docs/scan-to-print.gif (under 10 MB), with a link to an MP4. -->

## How it works

1. **Scan.** Put the object on the [printed A4 sheet](docs/scan-sheet-A4.pdf)
   and walk around it: standing, on one side, on its other side. The app takes
   the pictures and shows how much of each circle is done.
2. **Build.** Your own Mac turns the pictures into a model and scales it to the
   length you measured. The pictures go only from your phone to your Mac.
3. **Check.** Holes, loose parts, size and missing sides are checked. You get
   an STL and a 3MF, or a clear reason why not.
4. **Print.** Open it in your slicer. Nothing goes to a printer by itself.

## What you need

- an iPhone or iPad Pro **with LiDAR**, iOS 17 or later
- a Mac with Xcode; macOS 15 for objects you lay down between circles
- a free Apple account (you then install the app again every 7 days; your
  scans stay)
- a ruler, and a printer for the A4 sheet

It is not in the App Store, so you install it yourself with Xcode.

## Start

1. Download the project. In Terminal:

   ```sh
   git clone https://github.com/macrokinetic-ai/lidar-scan-to-print.git
   cd lidar-scan-to-print
   ```

2. [Put the app on your iPhone](App/README.md#put-it-on-your-own-iphone).
3. Print the [scan sheet](docs/scan-sheet-A4.pdf) at 100%.
4. Connect the phone to the Mac, once. This shows a 6-digit code; in the app
   tap **...** (top right) > **Mac helper**, choose your Mac and type it:

   ```sh
   swift run -c release scan2print pair
   ```

5. Before you send a scan, start this and leave it running. The models are
   saved in `Documents/scan2print-projects`:

   ```sh
   swift run -c release scan2print serve
   ```

More commands: [The Swift side](#the-swift-side).

## What to expect

- **Works best:** matt things with a pattern, about 5 to 30 cm.
- **Often fails:** shiny, clear, one-colour or very thin things (3 mm legs).
  Paper tape with pen marks helps.
- **How exact:** in the one full scan we have measured, a glossy printed pony,
  half of the surface was within about 0.6 mm of its design and 95% within
  2.9 mm, after matching the size. It was good enough to print, with one rough
  leg. We need more scans to know what is normal.
- Tested on one phone so far, an iPhone 13 Pro.

## How to help

You do not have to write code.

- **Try a scan and tell us.** A failed scan is just as useful.
  [Open an issue](https://github.com/macrokinetic-ai/lidar-scan-to-print/issues/new).
- **Report a problem**, or say which words in the app were not clear.
- **Translate** the app into your language.
- **Write code**, or test on another iPhone or iPad.

[CONTRIBUTING.md](CONTRIBUTING.md) says how, and
[open tasks](docs/open-tasks.md) has things to start with.

## The Swift side

One phrase: scan on the phone -> the app says honestly whether the data is
enough -> the Mac rebuilds, checks, scales -> Bambu Studio opens with the
model on the plate -> a person presses Print. Nothing ever goes to a
printer by itself.

```sh
# Build everything Swift (works with Command Line Tools alone, no Xcode):
swift build

# Run every check - mesh rules, enough-to-print, skins, connectors,
# pairing/upload loopback:
swift run selftest

# Does Apple photogrammetry run on this Mac?
swift run scan2print check-photogrammetry

# Photos -> checked, scaled STL + 3MF + report:
swift run scan2print build <folder with images/> --longest-mm 75 --detail full
# add --open to open the 3MF in Bambu Studio (route 1; never prints by itself)
# add --close-bottom / --close-holes to cap holes (OFF by default; every
# capped place is listed in the report as amber)
# add --bottom-skipped when the object could not be turned over: missing
# pictures from below then do not fail it, and the report says the bottom
# was not scanned (the app sends this choice by itself)
# add --cut-below-mm 12 to leave out a stand: everything lower than 12 mm (in
# the scan's own size) goes, and the report says the new under side is made up
# add --check-line-mm 99.5 when the 100 mm line on the printed scan sheet is
# not exactly 100 mm on paper

# The size by the printed scan sheet (docs/scan-sheet-A4.pdf, print at 100%),
# from an earlier rebuild:
swift run scan2print sheet <folder with images/> <output>/rebuilt-cameras.csv

# Join the positions of an earlier rebuild by their shape again:
swift run -c release scan2print join <output> joined.obj

# Check an existing mesh instead of photos:
swift run scan2print check model.obj --longest-mm 75

# Mac helper for the app (pairing by a code shown here; no open port
# without pairing):
swift run scan2print pair     # shows the 6-digit code, waits for the phone
swift run scan2print serve    # receives projects from paired phones
```

`--longest-mm` is the longest side of the smallest upright box the object fits
in, whatever way it stood on the table (for the test pony 85.4 mm, not the
82.1 mm along its body). The report gives all three sizes: check one more.

### An object that was laid down between circles

Apple's engine places pictures by whatever has most marks. On a plain object
that is the table or the sheet, so circles with the object in another position
come out wrong or are left out. `build` therefore:

1. rebuilds everything, and checks with the direction of gravity stored in
   each picture that every position was joined by the object, not the table;
2. if not, rebuilds each position alone, hides the background with those
   models, and rebuilds all together (up to five rebuilds, so it takes longer);
3. if there is no pattern to join by (shiny things), fits the positions onto
   each other by their shape, and takes each place from the circle that saw it
   best. The report says so, and how far the circles lie apart;
4. if they still do not fit, uses the first position only, fails, and says so.

Joining by shape, measured: a made pony with a known shape came out 0.2 mm
from it (middle value; 95% within 0.6 mm). A real scan of a glossy 3D-printed
pony came out 0.6 mm from its design (95% within 2.9 mm): good enough to
recognise and print, with some rough spots. Matt things come out better.

The app writes `circles.json` next to the pictures: which circle each one
belongs to. Older scans have none; then the pictures the engine leaves out are
taken as the moved object. Needs macOS 15; older Macs do step 1 only.

An object with one plain colour that looks alike from several sides (a bare
box, a round vase) cannot be joined and is refused. Small pieces of paper tape
with pen marks give it something to hold on to.

Synthetic test sets with a KNOWN true size (made pictures, not real scans
- they prove the pipeline, never the accuracy of a real phone scan):

```sh
# The pony file is not in this repository; use an STL of your own.
PONY_STL=/path/to/your-model.stl OUT_DIR=/tmp/test-sets \
  Tools/blender/render_test_sets.sh
```

| Piece | Where | State |
|---|---|---|
| Shared mesh checks (same rules as scan_to_print.py, plus close-bottom/holes and naming the open side) | `Sources/ScanToPrintCore` | tested, `swift run selftest` |
| "Enough to print / Not yet" checks incl. camera coverage | `Sources/ScanToPrintCore` | tested |
| Mac helper CLI | `Sources/scan2print` | works end to end on the synthetic sets |
| Phone-to-Mac transfer + pairing | `Sources/ScanToPrintTransfer` | loopback-tested |
| Printer connectors + test kit | `Sources/ScanToPrintConnectors` | see its README table |
| iPhone/iPad app | `App/` | runs on an iPhone 13 Pro and in the Simulator; one full three-circle scan done, the newest scan hints not yet tried by a person (see App/README.md) |
| Skins A/B/C | `Skins/` | JSON validated incl. 4.5:1 contrast |

### Measured accuracy - MADE PICTURES, NOT A PHONE SCAN

Every number below comes from Blender-rendered test sets with a known true
size (`Tools/blender/render_test_sets.sh`). They prove the pipeline and
show what camera coverage does; they say NOTHING about a real phone scan,
whose numbers wait for the real-iPhone test (BRIEF "Proof").

Sizes. The longest side is locked by the typed measurement; the other two
axes carry the real error:

| Set | True (mm) | Rebuilt (mm) | Error (mm) |
|---|---|---|---|
| Pony, 82 pics, NOTHING between -75° and +15° | 82.06 × 75.00 × 52.23 | 82.06 × 77.15 × 52.30 | set / **+2.15** / +0.07 |
| Pony, same + low rings at -20° and -45° (124 pics) | " | 82.06 × 75.10 × 52.03 | set / **+0.10** / -0.20 |
| Box, 82 pics, no low rings | 60.00 × 40.00 × 20.00 | 60.00 × 40.25 × 21.94 | set / +0.25 / **+1.94** |
| Box, same + low rings (124 pics) | " | 60.00 × 40.10 × 20.20 | set / +0.10 / **+0.20** |

The ~2 mm was ONE cause: the band the cameras never saw (below +15°)
is invented by Apple's reconstruction and bulges downward. Two full rings
from below fix it; picture count and resolution barely move it.

Surface distance (rebuilt against the original, after alignment) and the
"legs really seen apart" count (a horizontal slice at mid-leg height;
the original pony cuts 4 separate legs there):

| Camera plan | mean (mm) | 95% (mm) | largest (mm) | legs (of 4) |
|---|---|---|---|---|
| 82 @ 1200 px, full | 0.42 | 1.83 | 9.0 (bottom) | 1 |
| 82 @ 2000 px, full | 0.26 | 1.03 | 5.5 (bottom) | 2 |
| 124 @ 1200 px + low rings, full | 0.13 | 0.27 | 1.6 | **4** |
| 124 @ 1200 px + low rings, raw | 0.11 | 0.25 | 2.0 | **4** |
| 242 @ 1600 px + low rings, full | 0.10 | 0.23 | 1.1 | **4** |
| 242 @ 1600 px + low rings, raw | 0.11 | 0.23 | 1.4 | **4** |

What brings what back: the LOW RINGS bring back the legs, the under side
and the last 2 mm of size truth. More and bigger pictures polish the
tail of the error (max 1.6 -> 1.1 mm). `.raw` changed nothing measurable
here. Nothing tried brought back the pony's engraved face (eyes, mouth,
~0.3 mm deep): that relief sits at the same scale as the remaining error,
and the painted speckle hides it. Overall size alone hides all of this -
which is why the checks measure coverage and surface, not just the box.

# The Blender script

The older tool in this repository. It cleans a mesh you already have (OBJ) and
writes an STL **in real millimetres**, only if the mesh is printable. If not,
you get no STL and a report that says why. It needs Blender, not a phone.

![Demo: a scanned pawn before cleanup, after cleanup, the report, and a broken mesh that fails](docs/demo.gif)

([MP4 version](docs/demo.mp4))

| Before (`samples/demo.obj`) | After (`demo.stl`, PASS) |
|---|---|
| ![Before: pawn with a red floor fragment, red floating specks and stray edges, and an amber open seam](docs/before.png) | ![After: one clean green pawn, 80.00 mm tall](docs/after.png) |

## What it does

1. Imports the OBJ. The original file is only read, never changed (the report
   includes its SHA-256 before and after).
2. Rejects point-only input (vertices but no faces) with a clear message.
3. Picks the object by name (`--object NAME`) or keeps the largest connected
   part (`--largest-part`).
4. Merges duplicate vertices closer than `--merge-distance`.
5. Removes loose edges and loose vertices (geometry with no faces). With
   `--largest-part` every other part is removed too; with `--object` you can
   remove small parts with `--min-part-faces N` (off by default).
6. Scales the mesh so that one distance you measured on the real object comes
   out right in millimetres.
7. Recalculates normals so they point outwards.
8. Checks for open (boundary) edges and non-manifold edges.
9. Writes a binary STL (1 unit = 1 mm) **only if both counts are 0**.
   Otherwise it writes no STL and exits with a non-zero code.

It prints a human-readable report and can also write it as JSON.

## What it does not do

It does **not** fill holes, remesh (voxel or otherwise), smooth, decimate,
thicken thin walls or fix self-intersections. Those repairs all invent
geometry that the scanner never saw, and the tool would be guessing about the
shape of your part. It would rather fail loudly and let you decide.

## Quick start

You need [Blender 4.5 LTS](https://www.blender.org/download/lts/) (5.3 also
works). No add-on, no extra Python packages.

```sh
git clone https://github.com/macrokinetic-ai/lidar-scan-to-print.git
cd lidar-scan-to-print

# macOS default path. With Homebrew it is /opt/homebrew/bin/blender,
# on Linux usually just `blender`.
BLENDER=/Applications/Blender.app/Contents/MacOS/Blender

# The demo mesh: cleans up, passes, writes demo.stl (80 mm tall)
"$BLENDER" -b --factory-startup -P scan_to_print.py -- \
  --input samples/demo.obj --output demo.stl --largest-part \
  --measure-a 0,0,0 --measure-b 0,0,0.0786 --known-mm 80 \
  --report demo-report.json

# The broken mesh: fails, exit code 1, no broken.stl
"$BLENDER" -b --factory-startup -P scan_to_print.py -- \
  --input samples/broken.obj --output broken.stl --largest-part \
  --measure-a 0,0,0 --measure-b 0,0,0.0786 --known-mm 80 \
  --report broken-report.json
echo "exit code: $?"

# Run the tests
make test BLENDER="$BLENDER"
```

All options:

```text
--input FILE.obj        scanned mesh (read only)
--output FILE.stl       written only on PASS; an old file at this path is deleted first
--object NAME           use only this object from the OBJ          } pick one
--largest-part          join all objects, keep the largest part    }
--measure-a X,Y,Z       calibration point A (Blender coordinates, see below)
--measure-b X,Y,Z       calibration point B
--known-mm MM           real distance between A and B in millimetres
--report FILE.json      also write the report as JSON
--merge-distance D      merge vertices closer than D input units (default 0.0001,
                        which is 0.1 mm for a scan in metres)
--min-part-faces N      remove connected parts with fewer than N faces (default 0 = off)
```

Exit codes: `0` PASS (STL written), `1` FAIL (no STL), `2` bad input or
arguments (no STL).

## Scale calibration

Phone LiDAR scans are usually close to the right size but rarely exact, and
the OBJ is in metres while slicers expect millimetres. You give the tool one
measurement you trust and it scales everything from that:

```text
scale factor = known_mm / |B - A|
```

**Choosing the two points**

1. Measure something on the real object with calipers or a ruler: overall
   height, the width of a flat base, the distance between two holes.
   Pick the **longest** distance you can measure well, between features the
   scan captured cleanly (sharp edges, flat faces). An error of 0.5 mm in
   where you click matters less over 100 mm than over 10 mm.
2. Open the OBJ in Blender with *File > Import > Wavefront (.obj)* and the
   default settings (Blender turns the OBJ's Y-up into Z-up; the script does
   the same).
3. Press Tab for Edit Mode, click the vertex at one end, press N, and read the
   coordinates under *Item > Vertex* with **Global** selected (not Local: the
   importer rotates the object). Do the same for the other end.
4. Pass them as `--measure-a` and `--measure-b`, and the real distance as
   `--known-mm`.

The points do not have to be exact vertices. If either point is far from the
mesh (more than 5 % of the A-B distance), the report prints a warning,
because that usually means OBJ coordinates (Y up) were used instead of
Blender coordinates (Z up).

**Worked example (`samples/demo.obj`)**

The pawn is 80 mm tall in real life. Its bottom centre is at `0,0,0` and its
top is at `0,0,0.0786` in Blender coordinates, so the scan thinks it is
78.6 mm tall (about 1.75 % small, which is typical).

```text
|B - A|      = 0.0786 (metres in the file)
scale factor = 80 / 0.0786 = 1017.81
result       = every coordinate x 1017.81, the STL is 80.00 mm tall
```

## Reading the report

```text
before          1479 vertices, 4186 edges, 2720 faces
merged          77 duplicate vertices (distance 0.0001 input units)
loose removed   9 edges, 12 vertices
parts           9 found, 8 removed (32 faces)  [kept largest part only]
normals         recalculated outwards
after           1346 vertices, 4032 edges, 2688 faces
calibration     |B - A| = 0.0786 input units = 80 mm
scale factor    1017.81 (input units -> mm)
size (mm)       X 32.38  x  Y 32.51  x  Z 80.00
open edges      0   (boundary edges, must be 0)
non-manifold    0   (edges with 3+ faces or flipped neighbours, must be 0)
volume          19574.0 mm^3 (19.57 cm^3)
RESULT          PASS
```

| Field | Meaning |
|---|---|
| before / after | Vertex, edge and face counts of the chosen object(s) before and after cleanup. |
| merged | Vertices welded because they sat on top of another vertex (seams between scan chunks or texture islands). |
| loose removed | Edges with no face, and vertices with no edge. They cannot be printed. |
| parts | Connected pieces found and removed, and the rule used. Floor fragments and floating specks end up here. |
| calibration / scale factor | Your measurement and the factor that turns file units into millimetres. |
| size (mm) | Bounding box of the result. Check it against the real object. |
| open edges | Edges used by only one face, i.e. the border of a hole. Must be 0. |
| non-manifold | Edges shared by three or more faces, or by two faces that disagree about inside and outside. Must be 0. |
| volume | Enclosed volume, only shown when the mesh is closed. Handy for a material estimate. |
| RESULT | PASS (STL written, exit 0), FAIL (no STL, exit 1) or ERROR (bad input, exit 2). |

The JSON report has the same fields plus the input SHA-256, the Blender
version, warnings and the reasons for the result.

**When you get FAIL**

- Open the OBJ in Blender, go to Edit Mode, and use *Select > Select All by
  Trait > Non Manifold* to see the problem edges. Fix them by hand (for small
  holes *Face > Fill* or *Grid Fill* is often enough; that is your decision
  about the shape, not the tool's).
- Or rescan, paying attention to the area around the open edges (often the
  underside or deep recesses the scanner could not see).
- If the open edges are on a separate scrap, use `--largest-part` or
  `--min-part-faces`.
- If the scan has duplicate vertices that are slightly further apart than the
  default, try a larger `--merge-distance` (and check that small details
  survive).

## Compared with a slicer-only workflow

Many people drop the scan straight into a slicer. Slicers often repair meshes
automatically and silently.

| | Slicer only | lidar-scan-to-print |
|---|---|---|
| Hole handling | Often closed automatically; you may not notice | Reported as open edges; FAIL, no STL |
| Non-manifold edges | Often repaired or ignored silently | Counted and reported; FAIL |
| Scale | Metres read as millimetres (a 79 mm part shows up as 0.08 mm), or converted and then scaled by eye | Scaled from a real measurement, in mm |
| Floating scraps, floor | Printed as extra islands unless you delete them | Removed and counted |
| Record of what changed | Usually none | Report and JSON with counts before/after |
| Geometry invented | Sometimes (hole filling) | Never |

The slicer is still where you orient, support and slice the part. This tool
sits before it and makes sure the input is what you think it is.

## Supported input

- Wavefront OBJ files **with faces**, as exported by compatible iPhone LiDAR
  scanner apps (and most other photogrammetry or scanning tools).
- Point-cloud exports (vertices only) are rejected; export a mesh instead.
- Textures and materials are ignored; only the geometry is used.

The samples in `samples/` are synthetic and generated by
`samples/make_samples.py` (`python3 samples/make_samples.py`). They are not
real scans.

*Trademark note: iPhone is a trademark of Apple Inc. This project is not
affiliated with, sponsored or endorsed by Apple Inc. or by any scanner app
maker.*

## Tested with

- Blender 4.5 LTS (4.5.18), macOS arm64
- Blender 5.3.0, macOS arm64

The script only uses `bpy.ops.wm.obj_import`, `bpy.ops.wm.stl_export` and
`bmesh`, which exist in both. A GitHub Actions workflow
(`.github/workflows/test.yml`) runs the tests with Blender 4.5 LTS on Linux.

Run the tests with `make test BLENDER=/path/to/blender` or
`BLENDER=/path/to/blender tests/run_tests.sh`. They check that the demo passes
and the STL has the expected size in mm, that the broken mesh fails with
exit code 1 and no STL, that point-only input is rejected, that the input OBJ
is byte-identical after each run, and the calibration maths.

The demo video and images are rebuilt with `docs/make_demo.sh` (needs ffmpeg
and Python with Pillow).

## Licence

Two licences, by part. Each code file also says its own in the first lines.

| Part | Licence |
|---|---|
| **The iPhone app and the Mac tool:** `App/`, `Sources/`, `SwiftTests/`, `Skins/`, `design/`, `Package.swift`, the scan sheet, `Tools/scan_sheet.py`, `Tools/analysis/`, and the documents | [MIT](LICENSE) |
| **The Blender parts:** `scan_to_print.py` with its `tests/`, `samples/`, `Makefile`, `.github/` and demo (the scripts, pictures and film in `docs/`), and `Tools/blender/` | [GPL-3.0-or-later](LICENSES/GPL-3.0-or-later.txt) |

The app and the Mac tool do not use the Blender parts. Those stay under the
GPL because scripts that use Blender's Python API (`bpy`) run inside Blender,
which is GPL software, and Blender's licensing guidance asks for a compatible
licence.

No third-party code is included. The app and the Mac tool use only Apple's own
frameworks. The helper scripts need tools you install yourself: OpenCV, NumPy,
SciPy, Pillow, Blender and ffmpeg.

Benny Chan – MacroKinetic MediaTech Limited, London
