#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Rebuild docs/demo.mp4, docs/demo.gif, docs/before.png, docs/after.png.
# Needs: Blender ($BLENDER), python3 with Pillow, ffmpeg with libx264.
set -eu
BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/scan2print-demo.XXXXXX")"
BUILD="$(cd "$BUILD" && pwd)"
trap 'rm -rf "$BUILD"' EXIT
cd "$ROOT"

run() {  # run the tool, keep only the report block, hide local paths
    "$BLENDER" -b --factory-startup -P scan_to_print.py -- "$@" 2>/dev/null \
        | sed -n '/^=====/,$p' | sed -e "s|$BUILD/||g" -e "s|$ROOT/||g" || true
}
run --input samples/demo.obj --output "$BUILD/demo.stl" --largest-part \
    --measure-a 0,0,0 --measure-b 0,0,0.0786 --known-mm 80 > "$BUILD/report_demo.txt"
run --input samples/broken.obj --output "$BUILD/broken.stl" --largest-part \
    --measure-a 0,0,0 --measure-b 0,0,0.0786 --known-mm 80 > "$BUILD/report_broken.txt"
test -f "$BUILD/demo.stl"

"$BLENDER" -b --factory-startup -P docs/render_demo.py -- "$BUILD/frames" "$BUILD/demo.stl" 120 >/dev/null
python3 docs/compose_demo.py "$BUILD" docs

ffmpeg -loglevel error -y -framerate 24 -i "$BUILD/seq/%05d.png" \
    -c:v libx264 -pix_fmt yuv420p -crf 26 -preset slow -movflags +faststart docs/demo.mp4
ffmpeg -loglevel error -y -framerate 24 -i "$BUILD/seq/%05d.png" \
    -vf "fps=10,scale=640:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse=dither=bayer:bayer_scale=4" \
    docs/demo.gif
ls -l docs/demo.mp4 docs/demo.gif docs/before.png docs/after.png
