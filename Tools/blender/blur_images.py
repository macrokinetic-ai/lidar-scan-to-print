# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""Blur every PNG in a directory in place (Gaussian blur, Pillow).

Used after render_test_sets.py --set blurred: that renders the pony from
the exact same camera places as "good", sharp; this then blurs every frame,
the same amount, so the bad set looks like a scan taken while the phone
kept moving. Plain `python3`, not Blender's bundled Python (which does not
have Pillow) - see render_test_sets.sh for the two-step pipeline.

    python3 Tools/blender/blur_images.py --dir .../pony-blurred --radius 6
"""
import argparse
import glob
import json
import os

from PIL import Image, ImageFilter


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--dir", required=True)
    p.add_argument("--radius", type=float, default=6.0, help="Gaussian blur radius, in pixels")
    args = p.parse_args()

    files = sorted(glob.glob(os.path.join(args.dir, "*.png")))
    if not files:
        raise SystemExit(f"no .png files found in {args.dir}")
    for f in files:
        img = Image.open(f)
        img = img.filter(ImageFilter.GaussianBlur(radius=args.radius))
        img.save(f)
    print(f"blurred {len(files)} images in {args.dir} (Gaussian radius {args.radius}px)")

    manifest_path = os.path.join(args.dir, "manifest.json")
    if os.path.isfile(manifest_path):
        with open(manifest_path) as fh:
            manifest = json.load(fh)
        manifest["post_process"] = f"Gaussian blur, radius {args.radius}px, applied by blur_images.py"
        with open(manifest_path, "w") as fh:
            json.dump(manifest, fh, indent=2, sort_keys=True)


if __name__ == "__main__":
    main()
