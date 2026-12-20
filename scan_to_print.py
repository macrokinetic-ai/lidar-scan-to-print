# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Benny Chan - MacroKinetic, London
#
# This program is free software: you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by the Free
# Software Foundation, either version 3 of the License, or (at your option)
# any later version. See the LICENSE file for details.
"""Turn a LiDAR scan OBJ into a checked, millimetre-scaled STL.

Run with Blender in background mode, for example:

    blender -b --factory-startup -P scan_to_print.py -- \
        --input samples/demo.obj --output demo.stl --largest-part \
        --measure-a 0,0,0 --measure-b 0,0,0.0786 --known-mm 80 \
        --report demo.json

Pipeline (in this order):
  1. import the OBJ (the input file is only read, never written)
  2. reject input without faces (point clouds)
  3. pick the mesh: one object by name (--object) or all objects joined
  4. merge duplicate vertices closer than --merge-distance (input units)
  5. remove loose vertices and loose edges (no faces)
  6. keep the largest connected part (--largest-part), or remove parts
     with fewer than --min-part-faces faces (off by default)
  7. scale so the distance between --measure-a and --measure-b becomes
     --known-mm millimetres
  8. recalculate normals so they point outwards
  9. check: 0 open boundary edges and 0 non-manifold edges
 10. export a binary STL (1 unit = 1 mm) only if the check passes

It never fills holes, remeshes, or invents geometry.

Exit codes: 0 = PASS (STL written), 1 = FAIL (no STL), 2 = input or usage
error (no STL).
"""

import argparse
import hashlib
import json
import math
import os
import sys

TOOL_NAME = "lidar-scan-to-print"
TOOL_VERSION = "0.1.0"

EXIT_PASS = 0
EXIT_FAIL = 1
EXIT_INPUT_ERROR = 2


class InputError(Exception):
    """The input cannot be processed (bad arguments, file, or geometry)."""


# ---------------------------------------------------------------------------
# Pure helpers (no Blender needed; covered by unit tests)
# ---------------------------------------------------------------------------

def parse_point(text):
    """Parse 'X,Y,Z' into a tuple of three floats."""
    parts = [p.strip() for p in str(text).split(",")]
    if len(parts) != 3:
        raise ValueError("expected X,Y,Z (three comma-separated numbers), got %r" % text)
    try:
        values = tuple(float(p) for p in parts)
    except ValueError:
        raise ValueError("expected X,Y,Z (three numbers), got %r" % text)
    if not all(math.isfinite(v) for v in values):
        raise ValueError("coordinates must be finite numbers, got %r" % text)
    return values


def scale_factor(point_a, point_b, known_mm):
    """Return (factor, distance) that turns |B - A| into known_mm millimetres.

    factor = known_mm / distance, where distance is measured in the units of
    the imported mesh (usually metres for scanner apps).
    """
    if not (isinstance(known_mm, (int, float)) and math.isfinite(known_mm) and known_mm > 0):
        raise ValueError("--known-mm must be a positive number, got %r" % known_mm)
    distance = math.sqrt(sum((b - a) ** 2 for a, b in zip(point_a, point_b)))
    if distance <= 1e-12:
        raise ValueError("--measure-a and --measure-b are the same point; "
                         "pick two points that are far apart")
    return known_mm / distance, distance


def sha256_file(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_parser():
    parser = argparse.ArgumentParser(
        prog="blender -b --factory-startup -P scan_to_print.py --",
        description="Clean, scale and check a scanned OBJ, then export a "
                    "millimetre STL only if the mesh is closed and manifold.")
    parser.add_argument("--input", required=True, help="input OBJ file (read only)")
    parser.add_argument("--output", required=True, help="output STL file (written only on PASS)")
    pick = parser.add_mutually_exclusive_group(required=True)
    pick.add_argument("--object", metavar="NAME",
                      help="use only the imported object with this name")
    pick.add_argument("--largest-part", action="store_true",
                      help="join all objects, keep only the largest connected part")
    parser.add_argument("--measure-a", required=True, type=parse_point, metavar="X,Y,Z",
                        help="first calibration point, Blender coordinates after a "
                             "default OBJ import (Z up)")
    parser.add_argument("--measure-b", required=True, type=parse_point, metavar="X,Y,Z",
                        help="second calibration point")
    parser.add_argument("--known-mm", required=True, type=float, metavar="MM",
                        help="real distance between the two points, in millimetres")
    parser.add_argument("--report", metavar="JSON", help="write a JSON report here")
    parser.add_argument("--merge-distance", type=float, default=0.0001, metavar="D",
                        help="merge vertices closer than D, in input units "
                             "(default 0.0001, i.e. 0.1 mm for a scan in metres)")
    parser.add_argument("--min-part-faces", type=int, default=0, metavar="N",
                        help="remove connected parts with fewer than N faces "
                             "(default 0 = keep every part)")
    return parser


def script_argv(argv):
    """Arguments after the first '--' (Blender passes everything else to itself)."""
    return argv[argv.index("--") + 1:] if "--" in argv else []


# ---------------------------------------------------------------------------
# Report formatting
# ---------------------------------------------------------------------------

def format_report(rep):
    lines = []
    add = lines.append
    add("=" * 64)
    add("%s %s  |  Blender %s" % (TOOL_NAME, TOOL_VERSION, rep.get("blender_version", "?")))
    add("=" * 64)
    add("input           %s" % rep.get("input"))
    if rep.get("input_sha256"):
        add("input sha256    %s (unchanged: %s)" % (rep["input_sha256"][:16] + "...",
                                                    "yes" if rep.get("input_unchanged") else "NO"))
    if "selection" in rep:
        add("selection       %s" % rep["selection"])
    b, a = rep.get("before"), rep.get("after")
    if b:
        add("before          %d vertices, %d edges, %d faces" % (b["vertices"], b["edges"], b["faces"]))
    c = rep.get("cleanup")
    if c:
        add("merged          %d duplicate vertices (distance %g input units)"
            % (c["merged_vertices"], c["merge_distance"]))
        add("loose removed   %d edges, %d vertices" % (c["loose_edges_removed"], c["loose_vertices_removed"]))
        add("parts           %d found, %d removed (%d faces)  [%s]"
            % (c["parts_found"], c["parts_removed"], c["parts_removed_faces"], c["part_rule"]))
        add("normals         recalculated outwards%s" % (" (flipped all)" if c.get("flipped_all") else ""))
    if a:
        add("after           %d vertices, %d edges, %d faces" % (a["vertices"], a["edges"], a["faces"]))
    cal = rep.get("calibration")
    if cal:
        add("calibration     |B - A| = %.6g input units = %g mm" % (cal["distance_input_units"], cal["known_mm"]))
        add("scale factor    %.6g (input units -> mm)" % cal["scale_factor"])
    d = rep.get("dimensions_mm")
    if d:
        add("size (mm)       X %.2f  x  Y %.2f  x  Z %.2f" % (d["x"], d["y"], d["z"]))
    if "boundary_edges" in rep:
        add("open edges      %d   (boundary edges, must be 0)" % rep["boundary_edges"])
        add("non-manifold    %d   (edges with 3+ faces or flipped neighbours, must be 0)"
            % rep["non_manifold_edges"])
        if rep.get("volume_mm3") is not None:
            add("volume          %.1f mm^3 (%.2f cm^3)" % (rep["volume_mm3"], rep["volume_mm3"] / 1000.0))
        else:
            add("volume          n/a (mesh is not closed)")
    for w in rep.get("warnings", []):
        add("warning         %s" % w)
    add("-" * 64)
    add("RESULT          %s" % rep["status"])
    for r in rep.get("reasons", []):
        add("  - %s" % r)
    if rep.get("output"):
        add("STL written     %s (binary, 1 unit = 1 mm)" % rep["output"])
    else:
        add("STL written     no")
    for step in rep.get("next_steps", []):
        add("next step       %s" % step)
    add("=" * 64)
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Blender pipeline
# ---------------------------------------------------------------------------

def _mesh_counts(bm_or_mesh):
    if hasattr(bm_or_mesh, "verts"):
        return {"vertices": len(bm_or_mesh.verts), "edges": len(bm_or_mesh.edges),
                "faces": len(bm_or_mesh.faces)}
    return {"vertices": len(bm_or_mesh.vertices), "edges": len(bm_or_mesh.edges),
            "faces": len(bm_or_mesh.polygons)}


def _connected_parts(bm):
    """Return a list of vertex lists, one per connected part (via edges)."""
    seen = set()
    parts = []
    for start in bm.verts:
        if start.index in seen:
            continue
        stack = [start]
        seen.add(start.index)
        part = []
        while stack:
            v = stack.pop()
            part.append(v)
            for e in v.link_edges:
                o = e.other_vert(v)
                if o.index not in seen:
                    seen.add(o.index)
                    stack.append(o)
        parts.append(part)
    return parts


def _part_faces(part):
    faces = set()
    for v in part:
        faces.update(f.index for f in v.link_faces)
    return len(faces)


def run_pipeline(args, rep):
    """Fill `rep` and return an exit code. Raises InputError for bad input."""
    import bpy
    import bmesh
    from mathutils import kdtree

    rep["blender_version"] = bpy.app.version_string

    in_path = os.path.abspath(args.input)
    out_path = os.path.abspath(args.output)
    rep["input"] = in_path
    if not os.path.isfile(in_path):
        raise InputError("input file not found: %s" % in_path)
    if not in_path.lower().endswith(".obj"):
        raise InputError("input must be an .obj file: %s" % in_path)
    if not out_path.lower().endswith(".stl"):
        raise InputError("output must end in .stl: %s" % out_path)
    if out_path == in_path:
        raise InputError("output path must differ from the input path")
    if args.merge_distance < 0 or args.min_part_faces < 0:
        raise InputError("--merge-distance and --min-part-faces must not be negative")
    try:
        factor, distance = scale_factor(args.measure_a, args.measure_b, args.known_mm)
    except ValueError as exc:
        raise InputError(str(exc))

    rep["input_sha256"] = sha256_file(in_path)

    # Remove a stale STL from an earlier run so FAIL never leaves an old file.
    if os.path.exists(out_path):
        os.remove(out_path)
        rep["removed_previous_output"] = True

    # 1. Import into an empty scene. Default axes: OBJ Y-up -> Blender Z-up,
    # the same as File > Import > Wavefront (.obj) with default settings.
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.wm.obj_import(filepath=in_path, forward_axis="NEGATIVE_Z", up_axis="Y",
                          use_split_objects=True, use_split_groups=False,
                          validate_meshes=True)
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    total_faces = sum(len(o.data.polygons) for o in meshes)
    if not meshes or total_faces == 0:
        n_verts = sum(len(o.data.vertices) for o in meshes)
        raise InputError("input has no faces (%d vertices, 0 faces). This looks like a point "
                         "cloud; export a mesh (OBJ with faces) from your scanner app instead."
                         % n_verts)
    rep["objects_in_file"] = sorted(o.name for o in meshes)

    # 3. Pick the object(s).
    if args.object is not None:
        chosen = [o for o in meshes if o.name == args.object]
        if not chosen:
            raise InputError("no object named %r; objects in file: %s"
                             % (args.object, ", ".join(rep["objects_in_file"])))
        rep["selection"] = "object %r" % args.object
    else:
        chosen = meshes
        rep["selection"] = "largest connected part of %d object(s)" % len(meshes)

    bm = bmesh.new()
    for obj in chosen:
        me = obj.data.copy()
        me.transform(obj.matrix_world)  # bake the import rotation
        bm.from_mesh(me)
        bpy.data.meshes.remove(me)
    rep["before"] = _mesh_counts(bm)

    # 4. Merge duplicate vertices.
    n = len(bm.verts)
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=args.merge_distance)
    cleanup = {"merge_distance": args.merge_distance, "merged_vertices": n - len(bm.verts)}

    # 5. Remove loose edges (no faces), then loose vertices (no edges).
    loose_edges = [e for e in bm.edges if not e.link_faces]
    bmesh.ops.delete(bm, geom=loose_edges, context="EDGES_FACES")
    loose_verts = [v for v in bm.verts if not v.link_edges]
    bmesh.ops.delete(bm, geom=loose_verts, context="VERTS")
    cleanup["loose_edges_removed"] = len(loose_edges)
    cleanup["loose_vertices_removed"] = len(loose_verts)

    # 6. Connected parts.
    bm.verts.index_update()
    bm.faces.index_update()
    parts = _connected_parts(bm)
    sized = [(_part_faces(p), p) for p in parts]
    if args.largest_part:
        keep = max(range(len(sized)), key=lambda i: sized[i][0]) if sized else -1
        drop = [sp for i, sp in enumerate(sized) if i != keep]
        cleanup["part_rule"] = "kept largest part only"
    elif args.min_part_faces > 0:
        drop = [sp for sp in sized if sp[0] < args.min_part_faces]
        cleanup["part_rule"] = "removed parts with < %d faces" % args.min_part_faces
    else:
        drop = []
        cleanup["part_rule"] = "kept all parts (--min-part-faces 0)"
    cleanup["parts_found"] = len(parts)
    cleanup["parts_removed"] = len(drop)
    cleanup["parts_removed_faces"] = sum(s for s, _ in drop)
    drop_verts = [v for _, p in drop for v in p]
    if drop_verts:
        bmesh.ops.delete(bm, geom=drop_verts, context="VERTS")
    if not bm.faces:
        raise InputError("nothing left after cleanup (every part was removed)")

    # Sanity check: are the calibration points on (or near) the kept mesh?
    tree = kdtree.KDTree(len(bm.verts))
    for i, v in enumerate(bm.verts):
        tree.insert(v.co, i)
    tree.balance()
    warnings = []
    for label, pt in (("A", args.measure_a), ("B", args.measure_b)):
        _, _, gap = tree.find(pt)
        if gap > 0.05 * distance:
            warnings.append("measure point %s %s is %.3g input units from the nearest vertex "
                            "(%.0f%% of |B - A|); check it is a point on the mesh, in Blender "
                            "coordinates (Z up)" % (label, ",".join("%g" % c for c in pt),
                                                    gap, 100.0 * gap / distance))

    # 7. Scale to millimetres (about the origin).
    bmesh.ops.scale(bm, vec=(factor, factor, factor), verts=list(bm.verts))
    rep["calibration"] = {"measure_a": list(args.measure_a), "measure_b": list(args.measure_b),
                          "distance_input_units": distance, "known_mm": args.known_mm,
                          "scale_factor": factor}

    # 8. Normals: consistent and outward.
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))

    # 9. Checks.
    boundary = sum(1 for e in bm.edges if len(e.link_faces) == 1)
    non_manifold = sum(1 for e in bm.edges
                       if len(e.link_faces) > 2 or (len(e.link_faces) == 2 and not e.is_contiguous))
    closed = boundary == 0 and non_manifold == 0
    volume = None
    if closed:
        volume = bm.calc_volume(signed=True)
        if volume < 0:  # every face inside-out; flip once so normals point out
            bmesh.ops.reverse_faces(bm, faces=list(bm.faces))
            volume = -volume
            cleanup["flipped_all"] = True
    rep["cleanup"] = cleanup
    rep["after"] = _mesh_counts(bm)
    xs, ys, zs = zip(*(v.co[:] for v in bm.verts))
    rep["dimensions_mm"] = {"x": max(xs) - min(xs), "y": max(ys) - min(ys), "z": max(zs) - min(zs)}
    rep["boundary_edges"] = boundary
    rep["non_manifold_edges"] = non_manifold
    rep["closed"] = closed
    rep["volume_mm3"] = volume
    rep["warnings"] = warnings

    reasons = []
    if boundary:
        reasons.append("%d open boundary edges: the mesh has holes or open borders" % boundary)
    if non_manifold:
        reasons.append("%d non-manifold edges: some edges are shared by 3+ faces or by faces "
                       "that cannot agree on inside/outside" % non_manifold)

    if reasons:
        rep["status"] = "FAIL"
        rep["reasons"] = reasons
        rep["next_steps"] = [
            "open the OBJ in Blender, Edit Mode > Select > Select All by Trait > Non Manifold, "
            "and repair the highlighted edges by hand",
            "or rescan the object, covering the area around the open edges",
            "this tool does not fill holes on purpose: it will not invent geometry"]
        bm.free()
        return EXIT_FAIL

    # 10. Export STL (binary, 1 unit = 1 mm). Write to a temp file, then rename.
    me = bpy.data.meshes.new("scan_to_print")
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new("scan_to_print", me)
    bpy.context.scene.collection.objects.link(obj)
    for o in bpy.context.scene.objects:
        o.select_set(o is obj)
    bpy.context.view_layer.objects.active = obj
    tmp_path = out_path + ".partial"
    bpy.ops.wm.stl_export(filepath=tmp_path, ascii_format=False, export_selected_objects=True,
                          global_scale=1.0, use_scene_unit=False, forward_axis="Y", up_axis="Z",
                          apply_modifiers=False)
    os.replace(tmp_path, out_path)
    rep["status"] = "PASS"
    rep["reasons"] = ["0 open boundary edges and 0 non-manifold edges"]
    rep["output"] = out_path
    return EXIT_PASS


def main(argv):
    parser = build_parser()
    args = parser.parse_args(script_argv(argv))  # exits with code 2 on bad usage
    rep = {"tool": TOOL_NAME, "version": TOOL_VERSION, "status": "ERROR",
           "output": None, "reasons": []}
    try:
        code = run_pipeline(args, rep)
    except InputError as exc:
        rep["status"] = "ERROR"
        rep["reasons"] = [str(exc)]
        code = EXIT_INPUT_ERROR
    if rep.get("input_sha256") and os.path.isfile(rep["input"]):
        rep["input_unchanged"] = sha256_file(rep["input"]) == rep["input_sha256"]
    rep["exit_code"] = code
    print(format_report(rep))
    if args.report:
        with open(args.report, "w", encoding="utf-8") as handle:
            json.dump(rep, handle, indent=2, sort_keys=True)
            handle.write("\n")
    return code


if __name__ == "__main__":
    try:
        import bpy  # noqa: F401
    except ImportError:
        sys.exit("Run this script with Blender: "
                 "blender -b --factory-startup -P scan_to_print.py -- --help")
    sys.exit(main(sys.argv))
