#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
#
# Renders every synthetic test set for job file Part A: the Pony (good,
# missing-side, no-bottom, blurred) and the box (good). Big output files go
# outside the repo, per the job file ("not in git, not on the internal
# drive"): default OUT_DIR is /Volumes/extendhd2/temp-3d/scan-to-print.
#
#   BLENDER=/path/to/blender PONY_STL=/path/to/pony-v1-AB.stl \
#     Tools/blender/render_test_sets.sh
#
# Takes a few minutes at the default resolution/samples; pass RES/SAMPLES to
# go faster for a smoke test.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
PONY_STL="${PONY_STL:?set PONY_STL to the path of pony-v1-AB.stl}"
OUT_DIR="${OUT_DIR:-/Volumes/extendhd2/temp-3d/scan-to-print}"
RES="${RES:-1200}"
SAMPLES="${SAMPLES:-32}"
# Scales with RES (checked by eye at RES=400/radius=6 and RES=1200/radius=18):
# blur radius is in absolute pixels, so a higher-res render needs a bigger
# radius for the same look.
BLUR_RADIUS="${BLUR_RADIUS:-$((RES * 6 / 400))}"

mkdir -p "$OUT_DIR"

render() {
    subject="$1"; shift
    set_name="$1"; shift
    echo "=== rendering $subject / $set_name ==="
    "$BLENDER" -b --factory-startup -P "$HERE/render_test_sets.py" -- \
        --subject "$subject" --set "$set_name" --out-dir "$OUT_DIR" \
        --res "$RES" --samples "$SAMPLES" "$@"
}

render pony good         --stl "$PONY_STL" --true-height-mm 75
render pony missing-side --stl "$PONY_STL" --true-height-mm 75
render pony no-bottom    --stl "$PONY_STL" --true-height-mm 75
render pony blurred      --stl "$PONY_STL" --true-height-mm 75
render box  good         --box-mm 60,40,20

echo "=== blurring pony-blurred (Pillow, not Blender) ==="
python3 "$HERE/blur_images.py" --dir "$OUT_DIR/pony-blurred" --radius "$BLUR_RADIUS"

echo "done. Sets written under $OUT_DIR:"
for d in pony-good pony-missing-side pony-no-bottom pony-blurred box-good; do
    n=$(ls "$OUT_DIR/$d"/*.png 2>/dev/null | wc -l | tr -d ' ')
    echo "  $d: $n images"
done
