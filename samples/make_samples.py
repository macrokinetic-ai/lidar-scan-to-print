# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Benny Chan - MacroKinetic, London
"""Generate the sample meshes in this folder. No Blender needed.

    python3 samples/make_samples.py
    # or: blender -b --factory-startup -P samples/make_samples.py

Writes (deterministic, same bytes every run):
  demo.obj    a scan-like chess-pawn figure, Y up, in metres, about 1.75 %
              too small (like a real scan). It has duplicate vertices along
              a texture seam and a chunk border, one chunk with flipped
              winding, a floor fragment, floating specks and stray edges.
              The pipeline cleans it up and it PASSES.
  broken.obj  the same figure with a hole in the head and one fin face that
              makes a non-manifold edge. It must FAIL.
  points.obj  vertices only (a point cloud). It must be rejected.

The real pawn is 80 mm tall. In demo.obj the bottom pole is at (0, 0, 0)
and the top pole at (0, 0.0786, 0) in OBJ coordinates, which is
(0, 0, 0) and (0, 0, 0.0786) in Blender after a default OBJ import.
"""

import math
import os
import random

HERE = os.path.dirname(os.path.abspath(__file__))

TRUE_HEIGHT_MM = 80.0
FILE_HEIGHT = 0.0786             # what the "scanner" measured, in metres
UNIT = FILE_HEIGHT / TRUE_HEIGHT_MM  # file units per real millimetre
SEGMENTS = 48


def pawn_profile():
    """(height_mm, radius_mm) rings from bottom to top, poles excluded."""
    prof = [(0.0, 15.0), (0.6, 16.0), (4.5, 16.0), (6.5, 14.0), (8.5, 11.5),
            (11.0, 10.0), (16.0, 8.8), (24.0, 7.6), (32.0, 6.8), (40.0, 6.3),
            (45.0, 6.4), (47.0, 9.5), (49.5, 9.5), (51.5, 6.0), (55.0, 5.4)]
    # Head: sphere of radius 10 mm centred at 70 mm, from -57 degrees up.
    for k in range(13):
        a = math.radians(-57.0 + k * (147.0 - 0.0) / 13.0)
        prof.append((70.0 + 10.0 * math.sin(a), 10.0 * math.cos(a)))
    return prof


HEAD_START = 15  # index in the profile where the head chunk begins


def ring_points(rng, prof):
    """Noisy ring vertices in OBJ coordinates (x, y_up, z), metres."""
    phases = [rng.uniform(0, 2 * math.pi) for _ in range(6)]
    rings = []
    for j, (h, r) in enumerate(prof):
        ring = []
        for i in range(SEGMENTS):
            t = 2 * math.pi * i / SEGMENTS
            bump = (0.025 * math.sin(3 * t + phases[0] + 0.15 * h)
                    + 0.015 * math.sin(5 * t + phases[1] - 0.08 * h)
                    + 0.010 * math.sin(0.4 * h + phases[2]))
            jitter = rng.uniform(-0.004, 0.004)
            rr = r * (1.0 + bump + jitter)
            ring.append((rr * math.cos(t) * UNIT, h * UNIT, rr * math.sin(t) * UNIT))
        rings.append(ring)
    return rings


class Obj:
    def __init__(self, comment):
        self.lines = ["# " + c for c in comment.splitlines()]
        self.n = 0

    def v(self, p):
        self.lines.append("v %.7f %.7f %.7f" % p)
        self.n += 1
        return self.n

    def f(self, *idx):
        self.lines.append("f " + " ".join(str(i) for i in idx))

    def l(self, *idx):
        self.lines.append("l " + " ".join(str(i) for i in idx))

    def text(self, s):
        self.lines.append(s)

    def save(self, name):
        with open(os.path.join(HERE, name), "w", newline="\n") as fh:
            fh.write("\n".join(self.lines) + "\n")


def write_pawn(obj, rings, *, seam_dups, head_flipped, chunk_split, skip=None, fin=False):
    """Write the pawn surface. Returns nothing; faces wind outward unless flipped."""
    skip = skip or set()
    bottom = obj.v((0.0, 0.0, 0.0))
    idx = []  # idx[j][i] for i in 0..SEGMENTS (SEGMENTS = seam copy or wrap)
    for j, ring in enumerate(rings):
        if chunk_split and j == HEAD_START:
            # Chunk border: the head chunk re-writes the neck ring (duplicates).
            obj.text("# --- chunk 2 (head), re-uses the neck ring as new vertices ---")
            neck = [obj.v(p) for p in rings[j - 1]]
            neck.append(obj.v(rings[j - 1][0]) if seam_dups else neck[0])
            idx[j - 1] = (idx[j - 1], neck)
        row = [obj.v(p) for p in ring]
        row.append(obj.v(ring[0]) if seam_dups else row[0])
        idx.append(row)
    top = obj.v((0.0, FILE_HEIGHT, 0.0))

    def row_for(j, upper):
        r = idx[j]
        if isinstance(r, tuple):  # split ring: lower chunk uses [0], head uses [1]
            return r[1] if upper else r[0]
        return r

    def face(a, b, c, flipped):
        obj.f(*((a, c, b) if flipped else (a, b, c)))

    # Bottom cap (outward = facing down).
    r0 = row_for(0, False)
    for i in range(SEGMENTS):
        face(bottom, r0[i], r0[i + 1], False)
    for j in range(len(rings) - 1):
        in_head = j >= HEAD_START - 1 and chunk_split
        lo = row_for(j, upper=True) if in_head else row_for(j, upper=False)
        hi = row_for(j + 1, upper=in_head)
        flipped = head_flipped and in_head
        for i in range(SEGMENTS):
            if (j, i) in skip:
                continue
            face(lo[i], hi[i + 1], lo[i + 1], flipped)
            face(lo[i], hi[i], hi[i + 1], flipped)
    rt = row_for(len(rings) - 1, True)
    for i in range(SEGMENTS):
        face(top, rt[i + 1], rt[i], head_flipped and chunk_split)
    if fin:
        # One extra triangle on an existing body edge -> 3 faces on that edge.
        lo, hi = row_for(6, False), row_for(7, False)
        x, y, z = rings[6][3]
        tip = obj.v((x * 1.8, y, z * 1.8))
        obj.f(lo[3], hi[3], tip)


def make_demo():
    rng = random.Random(2027)
    prof = pawn_profile()
    rings = ring_points(rng, prof)
    obj = Obj("lidar-scan-to-print sample: demo.obj (generated by make_samples.py)\n"
              "Synthetic scan-like pawn, Y up, metres. Not a real scan.\n"
              "Calibration: bottom pole to top pole = 80 mm.")
    obj.text("o scan")
    obj.text("# --- chunk 1 (body) ---")
    write_pawn(obj, rings, seam_dups=True, head_flipped=True, chunk_split=True)

    # Floor fragment: a small patch of "table" 0.6 mm under the base.
    obj.text("# --- floor fragment (scanned table top) ---")
    y = -0.6 * UNIT
    grid = {}
    for a in range(4):
        for b in range(4):
            px = (-28 + a * 12 + rng.uniform(-1, 1)) * UNIT
            pz = (-28 + b * 12 + rng.uniform(-1, 1)) * UNIT
            grid[a, b] = obj.v((px, y + rng.uniform(-0.15, 0.15) * UNIT, pz))
    for a in range(3):
        for b in range(3):
            obj.f(grid[a, b], grid[a, b + 1], grid[a + 1, b + 1])
            obj.f(grid[a, b], grid[a + 1, b + 1], grid[a + 1, b])

    # Floating specks: tiny open triangle pairs around the figure.
    obj.text("# --- floating specks (scan noise) ---")
    for k in range(7):
        ang = 2 * math.pi * k / 7 + rng.uniform(-0.2, 0.2)
        h = rng.uniform(8, 70)
        dist = rng.uniform(19, 26)
        cx, cz = dist * math.cos(ang), dist * math.sin(ang)
        s = rng.uniform(1.2, 2.2)
        p = [obj.v(((cx + dx * s) * UNIT, (h + dy * s) * UNIT, (cz + rng.uniform(-0.5, 0.5)) * UNIT))
             for dx, dy in ((0, 0), (1, 0), (1, 1), (0, 1))]
        obj.f(p[0], p[1], p[2])
        obj.f(p[0], p[2], p[3])

    # Stray edges (wire strands) with no faces.
    obj.text("# --- stray edges (no faces) ---")
    for k in range(3):
        ang = rng.uniform(0, 2 * math.pi)
        pts = []
        for m in range(4):
            r = 20 + m * 3
            pts.append(obj.v((r * math.cos(ang + 0.1 * m) * UNIT,
                              (30 + 12 * k + 2 * m) * UNIT,
                              r * math.sin(ang + 0.1 * m) * UNIT)))
        obj.l(*pts)
    obj.save("demo.obj")


def make_broken():
    rng = random.Random(2027)
    prof = pawn_profile()
    rings = ring_points(rng, prof)
    obj = Obj("lidar-scan-to-print sample: broken.obj (generated by make_samples.py)\n"
              "Same pawn with a hole in the head and one fin face (non-manifold edge).\n"
              "This file must FAIL the check.")
    obj.text("o scan")
    hole = {(j, i) for j in range(20, 23) for i in range(10, 15)}
    write_pawn(obj, rings, seam_dups=False, head_flipped=False, chunk_split=False,
               skip=hole, fin=True)
    obj.save("broken.obj")


def make_points():
    rng = random.Random(2027)
    rings = ring_points(rng, pawn_profile())
    obj = Obj("lidar-scan-to-print sample: points.obj (generated by make_samples.py)\n"
              "Vertices only, no faces (a point cloud). This file must be rejected.")
    for ring in rings:
        for p in ring:
            obj.v(p)
    obj.save("points.obj")


if __name__ == "__main__":
    make_demo()
    make_broken()
    make_points()
    print("wrote demo.obj, broken.obj, points.obj in", HERE)
