# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Benny Chan - MacroKinetic, London
"""Add captions and text cards to the rendered frames (needs Pillow).

Called by docs/make_demo.sh:  python3 docs/compose_demo.py BUILD_DIR DOCS_DIR
Reads BUILD_DIR/frames/*.png, BUILD_DIR/report_demo.txt, report_broken.txt.
Writes BUILD_DIR/seq/00000.png ... and DOCS_DIR/before.png, after.png.
"""

import glob
import os
import sys

from PIL import Image, ImageDraw, ImageFont

BUILD, DOCS = sys.argv[1], sys.argv[2]
W, H = 960, 540
FPS = 24
BG = (24, 26, 30)
FG = (236, 236, 232)
DIM = (160, 164, 170)
GREEN = (120, 210, 140)
RED = (240, 80, 70)
AMBER = (255, 185, 40)
MAGENTA = (225, 70, 225)


def font(names, size):
    for n in names:
        for d in ("/System/Library/Fonts", "/System/Library/Fonts/Supplemental",
                  "/usr/share/fonts/truetype/dejavu"):
            p = os.path.join(d, n)
            if os.path.exists(p):
                return ImageFont.truetype(p, size)
    return ImageFont.load_default()


SANS = ["SFNS.ttf", "Helvetica.ttc", "DejaVuSans.ttf"]
MONO = ["SFNSMono.ttf", "Menlo.ttc", "DejaVuSansMono.ttf"]
F_TITLE = font(SANS, 44)
F_HEAD = font(SANS, 28)
F_BODY = font(SANS, 20)
F_MONO = font(MONO, 16)

seq_dir = os.path.join(BUILD, "seq")
os.makedirs(seq_dir, exist_ok=True)
counter = [0]


def emit(img, n=1):
    for _ in range(n):
        img.save(os.path.join(seq_dir, "%05d.png" % counter[0]))
        counter[0] += 1


def caption(img, head, lines, head_color=FG):
    """Dark band at the top with a heading and coloured legend lines."""
    img = img.convert("RGB")
    d = ImageDraw.Draw(img, "RGBA")
    band = 52 + 28 * len(lines)
    d.rectangle([0, 0, W, band], fill=(16, 17, 20, 215))
    d.text((24, 12), head, font=F_HEAD, fill=head_color)
    y = 52
    for text, color in lines:
        if color:
            d.rectangle([26, y + 6, 40, y + 20], fill=color)
        d.text((50 if color else 26, y), text, font=F_BODY, fill=FG)
        y += 28
    return img


def card(lines, title=None, title_color=FG, mono=False):
    img = Image.new("RGB", (W, H), BG)
    d = ImageDraw.Draw(img)
    y = 30
    if title:
        d.text((32, y), title, font=F_HEAD, fill=title_color)
        y += 50
    f = F_MONO if mono else F_BODY
    step = 21 if mono else 30
    for line in lines:
        color = FG
        if mono and "PASS" in line and line.startswith("RESULT"):
            color = GREEN
        elif mono and "FAIL" in line and line.startswith("RESULT"):
            color = RED
        elif mono and line.startswith(("open edges", "non-manifold")):
            count = line.split()[2 if line.startswith("open") else 1]
            color = GREEN if count == "0" else RED
        d.text((32, y), line, font=f, fill=color)
        y += step
    return img


def report_lines(name, keep):
    with open(os.path.join(BUILD, name), encoding="utf-8") as fh:
        lines = [l.rstrip() for l in fh if l.strip() and not l.startswith(("====", "----"))]
    return [l for l in lines if l.strip().split(" ")[0] in keep]


def frames(prefix):
    return sorted(glob.glob(os.path.join(BUILD, "frames", prefix + "_*.png")))


# 1. Title card (3 s)
title = card([], None)
d = ImageDraw.Draw(title)
d.text((60, 150), "lidar-scan-to-print", font=F_TITLE, fill=FG)
d.text((60, 215), "scanned OBJ  ->  cleaned, checked, millimetre STL", font=F_HEAD, fill=DIM)
d.text((60, 300), "Blender script  |  merge duplicates, drop loose bits, fix normals,", font=F_BODY, fill=FG)
d.text((60, 330), "scale from one known measurement, export only if watertight", font=F_BODY, fill=FG)
d.text((60, 440), "samples/demo.obj is synthetic sample data, not a real scan", font=F_BODY, fill=DIM)
emit(title, 3 * FPS)

# 2. Before turntable (5 s)
before_cap = ("BEFORE  samples/demo.obj (as exported)", [
    ("floor fragment, floating specks, stray edges: removed", RED),
    ("open seams from duplicate vertices: merged", AMBER),
    ("78.6 mm tall in scanner units; the real part is 80 mm", None)])
fr = frames("before")
for i, p in enumerate(fr):
    img = caption(Image.open(p), *before_cap)
    emit(img)
    if i == len(fr) // 8:
        img.save(os.path.join(DOCS, "before.png"))

# 3. After turntable (5 s)
after_cap = ("AFTER  demo.stl (PASS)", [
    ("one closed part, 0 open edges, 0 non-manifold edges", GREEN),
    ("scaled x1017.8 to 80.00 mm tall, normals outward", None)])
fr = frames("after")
for i, p in enumerate(fr):
    img = caption(Image.open(p), *after_cap, head_color=GREEN)
    emit(img)
    if i == len(fr) // 8:
        img.save(os.path.join(DOCS, "after.png"))

# 4. Report card (5 s)
keep = {"before", "merged", "loose", "parts", "normals", "after", "calibration", "scale",
        "size", "open", "non-manifold", "volume", "RESULT", "STL"}
emit(card(report_lines("report_demo.txt", keep), "The report (stdout + JSON)", mono=True), 6 * FPS)

# 5. Broken turntable (5 s)
broken_cap = ("samples/broken.obj", [
    ("open edges around a hole: not filled, we won't invent geometry", RED),
    ("fin face: one edge shared by 3 faces (non-manifold)", MAGENTA)])
for p in frames("broken"):
    emit(caption(Image.open(p), *broken_cap))

# 6. FAIL card (4 s)
keep_fail = {"open", "non-manifold", "volume", "RESULT", "-", "STL", "next"}
lines = [l if len(l) < 100 else l[:97] + "..."
         for l in report_lines("report_broken.txt", keep_fail)]
emit(card(lines + ["", "exit code 1, no STL file written"], "broken.obj: FAIL",
          title_color=RED, mono=True), 5 * FPS)

print("frames:", counter[0], "=", counter[0] / FPS, "s")
