# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""Surface-distance between a rebuilt mesh and the original (job 2, point 3):
aligns rebuilt -> original with ICP (many yaw starts, so no pose guess is
needed), then reports mean / 95% / largest distance and WHERE the largest
errors sit. Also counts the solid loops in a horizontal slice - the honest
"were the legs really seen apart?" number (original pony: 4 leg loops).

Pure numpy + scipy (KDTree). Distances are point-to-densely-sampled-surface,
so they carry a small sampling error (~0.05 mm at 2M samples); fine for the
millimetre questions asked here.

    venv/bin/python mesh_compare.py --original pony.stl --original-height-mm 75 \
        --rebuilt model.stl [--rebuilt-up Y|Z] [--slice-z-mm 12] --label pony-good
"""
import argparse
import json
import struct
import sys

import numpy as np
np.seterr(all="ignore")
from scipy.spatial import cKDTree


def load_stl(path):
    with open(path, "rb") as fh:
        data = fh.read()
    (count,) = struct.unpack_from("<I", data, 80)
    assert len(data) == 84 + 50 * count, f"not a binary STL: {path}"
    tris = np.frombuffer(data, dtype=np.uint8, offset=84)
    tris = tris.reshape(count, 50)[:, 12:48].copy().view("<f4").reshape(count, 3, 3)
    return tris.astype(np.float64)


def load_obj(path):
    vertices, faces = [], []
    with open(path) as fh:
        for line in fh:
            if line.startswith("v "):
                parts = line.split()
                vertices.append([float(parts[1]), float(parts[2]), float(parts[3])])
            elif line.startswith("f "):
                idx = [int(tok.split("/")[0]) - 1 for tok in line.split()[1:]]
                for k in range(1, len(idx) - 1):
                    faces.append([idx[0], idx[k], idx[k + 1]])
    v = np.array(vertices)
    f = np.array(faces)
    return v[f]  # (n, 3, 3)


def load_mesh(path):
    return load_stl(path) if path.lower().endswith(".stl") else load_obj(path)


def sample_surface(tris, n):
    """n points uniformly over the triangle soup, area-weighted."""
    a, b, c = tris[:, 0], tris[:, 1], tris[:, 2]
    areas = 0.5 * np.linalg.norm(np.cross(b - a, c - a), axis=1)
    probability = areas / areas.sum()
    rng = np.random.default_rng(7)
    chosen = rng.choice(len(tris), size=n, p=probability)
    r1 = np.sqrt(rng.random(n))
    r2 = rng.random(n)
    pts = (1 - r1)[:, None] * a[chosen] + (r1 * (1 - r2))[:, None] * b[chosen] \
        + (r1 * r2)[:, None] * c[chosen]
    return pts


def icp(source_pts, target_tree, target_pts, iterations=40):
    """Rigid ICP (rotation+translation, no scale: both are already in mm).
    Returns (R, t, rms)."""
    R = np.eye(3)
    t = np.zeros(3)
    src = source_pts.copy()
    for _ in range(iterations):
        dist, idx = target_tree.query(src, workers=-1)
        matched = target_pts[idx]
        src_centre = src.mean(axis=0)
        matched_centre = matched.mean(axis=0)
        H = (src - src_centre).T @ (matched - matched_centre)
        U, _, Vt = np.linalg.svd(H)
        D = np.diag([1, 1, np.sign(np.linalg.det(Vt.T @ U.T))])
        R_step = Vt.T @ D @ U.T
        t_step = matched_centre - R_step @ src_centre
        src = src @ R_step.T + t_step
        R = R_step @ R
        t = R_step @ t + t_step
    dist, _ = target_tree.query(src, workers=-1)
    return R, t, float(np.sqrt((dist ** 2).mean()))


def slice_loop_count(tris, z, min_length_mm=3.0):
    """How many separate solid outlines a horizontal plane at `z` cuts.
    Original pony at mid-leg height: 4 (four legs). Webbed legs: 1-2."""
    segments = []
    # Intersect each triangle with the plane: collect crossing segments.
    for tri in tris:
        above = tri[:, 2] > z
        if above.all() or (~above).all():
            continue
        points = []
        for i in range(3):
            p, q = tri[i], tri[(i + 1) % 3]
            if (p[2] > z) != (q[2] > z):
                s = (z - p[2]) / (q[2] - p[2])
                points.append(p + s * (q - p))
        if len(points) == 2:
            segments.append((points[0][:2], points[1][:2]))
    if not segments:
        return 0, 0.0
    # Union-find over segment endpoints snapped to a grid.
    snap = 0.05  # mm
    def key(pt):
        return (round(pt[0] / snap), round(pt[1] / snap))
    parent = {}
    def find(x):
        parent.setdefault(x, x)
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x
    def union(x, y):
        parent[find(x)] = find(y)
    length_by_root = {}
    for p, q in segments:
        union(key(p), key(q))
    for p, q in segments:
        root = find(key(p))
        length_by_root[root] = length_by_root.get(root, 0.0) + float(np.linalg.norm(p - q))
    # Re-root totals (roots can merge after sums started), then drop specks.
    totals = {}
    for root, length in length_by_root.items():
        totals[find(root)] = totals.get(find(root), 0.0) + length
    loops = [l for l in totals.values() if l >= min_length_mm]
    return len(loops), max(totals.values()) if totals else 0.0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--original", required=True)
    ap.add_argument("--original-height-mm", type=float, default=75.0)
    ap.add_argument("--rebuilt", required=True)
    ap.add_argument("--rebuilt-up", choices=["Y", "Z"], default="Z",
                    help="Y for job-1 outputs (pre Z-up fix); Z for new ones")
    ap.add_argument("--slice-z-mm", type=float, default=None,
                    help="horizontal slice height for the loop count (e.g. mid-leg)")
    ap.add_argument("--label", default="")
    ap.add_argument("--json-out", default=None)
    args = ap.parse_args()

    original = load_mesh(args.original)
    # Scale original so its Z height is the known true height, feet at z=0.
    z0, z1 = original[..., 2].min(), original[..., 2].max()
    original = original * (args.original_height_mm / (z1 - z0))
    original[..., 2] -= original[..., 2].min()
    original[..., 0] -= (original[..., 0].min() + original[..., 0].max()) / 2
    original[..., 1] -= (original[..., 1].min() + original[..., 1].max()) / 2

    rebuilt = load_mesh(args.rebuilt)
    if args.rebuilt_up == "Y":  # (x,y,z) -> (x,-z,y)
        rebuilt = rebuilt[..., [0, 2, 1]] * np.array([1.0, -1.0, 1.0])
    rebuilt[..., 2] -= rebuilt[..., 2].min()
    rebuilt[..., 0] -= (rebuilt[..., 0].min() + rebuilt[..., 0].max()) / 2
    rebuilt[..., 1] -= (rebuilt[..., 1].min() + rebuilt[..., 1].max()) / 2

    target_pts = sample_surface(original, 800_000)
    tree = cKDTree(target_pts)
    probe = sample_surface(rebuilt, 25_000)

    # ICP from 12 yaw starts: the reconstruction's yaw is arbitrary.
    best = None
    for yaw_deg in range(0, 360, 45):
        yaw = np.radians(yaw_deg)
        Rz = np.array([[np.cos(yaw), -np.sin(yaw), 0],
                       [np.sin(yaw), np.cos(yaw), 0], [0, 0, 1]])
        R, t, rms = icp(probe @ Rz.T, tree, target_pts, iterations=25)
        if best is None or rms < best[3]:
            best = (Rz, R, t, rms)
    Rz, R, t, rms = best
    transform = lambda pts: (pts @ Rz.T) @ R.T + t

    sample = transform(sample_surface(rebuilt, 150_000))
    dist, _ = tree.query(sample, workers=-1)
    order = np.argsort(dist)
    worst = sample[order[-200:]]
    worst_centre = worst.mean(axis=0)
    z_span = sample[:, 2].max() - sample[:, 2].min()

    def region(point):
        vertical = "bottom third" if point[2] < z_span / 3 else (
            "top third" if point[2] > 2 * z_span / 3 else "middle")
        return vertical

    result = {
        "label": args.label,
        "icp_rms_mm": round(rms, 3),
        "mean_mm": round(float(dist.mean()), 3),
        "p95_mm": round(float(np.percentile(dist, 95)), 3),
        "max_mm": round(float(dist.max()), 3),
        "worst_region": region(worst_centre),
        "worst_centre_xyz_mm": [round(float(v), 1) for v in worst_centre],
    }
    if args.slice_z_mm is not None:
        loops_orig, _ = slice_loop_count(original, args.slice_z_mm)
        rebuilt_aligned = transform(rebuilt.reshape(-1, 3)).reshape(rebuilt.shape)
        loops_rebuilt, _ = slice_loop_count(rebuilt_aligned, args.slice_z_mm)
        result["slice_z_mm"] = args.slice_z_mm
        result["slice_loops_original"] = loops_orig
        result["slice_loops_rebuilt"] = loops_rebuilt
    print(json.dumps(result, indent=2))
    if args.json_out:
        with open(args.json_out, "w") as fh:
            json.dump(result, fh, indent=2)


if __name__ == "__main__":
    main()
