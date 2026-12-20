# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Benny Chan - MacroKinetic, London
"""Render the README demo frames with Blender's Workbench engine.

Called by docs/make_demo.sh:
    blender -b --factory-startup -P docs/render_demo.py -- OUT_DIR DEMO_STL

Writes OUT_DIR/before_####.png, after_####.png, broken_####.png turntables.
Colours: grey = kept surface, red = loose bits (removed), amber = open
seams from duplicate vertices (merged), red tubes on broken = open edges,
magenta = non-manifold edge / fin face.
"""

import math
import os
import sys

import bmesh
import bpy

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
argv = sys.argv[sys.argv.index("--") + 1:]
OUT, DEMO_STL = argv[0], argv[1]
FRAMES = int(argv[2]) if len(argv) > 2 else 120
SCALE = 80.0 / 0.0786  # same calibration as the README example

GREY = (0.78, 0.78, 0.76, 1)
GREEN = (0.55, 0.78, 0.60, 1)
RED = (0.90, 0.16, 0.12, 1)
AMBER = (1.00, 0.70, 0.05, 1)
MAGENTA = (0.85, 0.10, 0.85, 1)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_WORKBENCH"
    sc.render.resolution_x, sc.render.resolution_y = 960, 540
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sh = sc.display.shading
    sh.light = "STUDIO"
    sh.color_type = "OBJECT"
    sh.show_cavity = True
    sh.cavity_type = "WORLD"
    sh.show_object_outline = False
    sh.show_specular_highlight = True
    world = bpy.data.worlds.new("bg")
    world.color = (0.11, 0.12, 0.14)
    sc.world = world
    sc.view_settings.view_transform = "Standard"
    pivot = bpy.data.objects.new("pivot", None)
    sc.collection.objects.link(pivot)
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = 40
    cam = bpy.data.objects.new("cam", cam_data)
    sc.collection.objects.link(cam)
    cam.location = (0, -230, 88)
    cam.rotation_euler = (math.radians(80.5), 0, 0)
    sc.camera = cam
    return pivot


def add_mesh(name, bm, color, pivot):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    obj = bpy.data.objects.new(name, me)
    obj.color = color
    obj.parent = pivot
    bpy.context.scene.collection.objects.link(obj)
    return obj


def add_tubes(name, segments, color, radius, pivot):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = radius
    cu.bevel_resolution = 2
    for a, b in segments:
        sp = cu.splines.new("POLY")
        sp.points.add(1)
        sp.points[0].co = (*a, 1)
        sp.points[1].co = (*b, 1)
    obj = bpy.data.objects.new(name, cu)
    obj.color = color
    obj.parent = pivot
    bpy.context.scene.collection.objects.link(obj)
    return obj


def import_scaled(path):
    """Import an OBJ like scan_to_print does and return a bmesh in mm."""
    bpy.ops.wm.obj_import(filepath=path)
    obj = [o for o in bpy.context.scene.objects if o.type == "MESH"][0]
    bm = bmesh.new()
    me = obj.data.copy()
    me.transform(obj.matrix_world)
    bm.from_mesh(me)
    bpy.data.objects.remove(obj)
    bmesh.ops.scale(bm, vec=(SCALE,) * 3, verts=list(bm.verts))
    return bm


def subset(bm, faces):
    """New bmesh with copies of the given faces."""
    out = bmesh.new()
    vmap = {}
    for f in faces:
        vs = []
        for v in f.verts:
            if v not in vmap:
                vmap[v] = out.verts.new(v.co)
            vs.append(vmap[v])
        out.faces.new(vs)
    return out


def turntable(pivot, prefix):
    sc = bpy.context.scene
    for i in range(FRAMES):
        pivot.rotation_euler = (0, 0, 2 * math.pi * i / FRAMES)
        sc.render.filepath = os.path.join(OUT, "%s_%04d.png" % (prefix, i))
        bpy.ops.render.render(write_still=True)


def before():
    pivot = reset()
    bm = import_scaled(os.path.join(ROOT, "samples", "demo.obj"))
    # Which faces belong to the figure? Merge a copy, find the largest part.
    work = bm.copy()
    bmesh.ops.remove_doubles(work, verts=list(work.verts), dist=0.1)
    work.faces.ensure_lookup_table()
    seen, parts = set(), []
    for f in work.faces:
        if f.index in seen:
            continue
        stack, part = [f], []
        seen.add(f.index)
        while stack:
            g = stack.pop()
            part.append(g.index)
            for e in g.edges:
                for h in e.link_faces:
                    if h.index not in seen:
                        seen.add(h.index)
                        stack.append(h)
        parts.append(part)
    main = set(max(parts, key=len))
    work.free()
    bm.faces.ensure_lookup_table()
    body = [f for f in bm.faces if f.index in main]
    loose = [f for f in bm.faces if f.index not in main]
    add_mesh("body", subset(bm, body), GREY, pivot)
    add_mesh("loose", subset(bm, loose), RED, pivot)
    wires = [(e.verts[0].co[:], e.verts[1].co[:]) for e in bm.edges if not e.link_faces]
    add_tubes("wires", wires, RED, 0.35, pivot)
    body_set = set(body)
    seams = [(e.verts[0].co[:], e.verts[1].co[:]) for e in bm.edges
             if len(e.link_faces) == 1 and e.link_faces[0] in body_set]
    add_tubes("seams", seams, AMBER, 0.3, pivot)
    turntable(pivot, "before")


def after():
    pivot = reset()
    bpy.ops.wm.stl_import(filepath=DEMO_STL)
    obj = [o for o in bpy.context.scene.objects if o.type == "MESH"][0]
    obj.color = GREEN
    obj.parent = pivot
    turntable(pivot, "after")


def broken():
    pivot = reset()
    bm = import_scaled(os.path.join(ROOT, "samples", "broken.obj"))
    open_edges = [(e.verts[0].co[:], e.verts[1].co[:]) for e in bm.edges if len(e.link_faces) == 1]
    nm = [e for e in bm.edges if len(e.link_faces) > 2]
    fin = set()
    for e in nm:
        fin.update(e.link_faces)
    fin_faces = [f for f in fin if sum(1 for ed in f.edges if len(ed.link_faces) == 1) >= 2]
    rest = [f for f in bm.faces if f not in fin_faces]
    add_mesh("body", subset(bm, rest), GREY, pivot)
    add_mesh("fin", subset(bm, fin_faces), MAGENTA, pivot)
    add_tubes("open", open_edges, RED, 0.45, pivot)
    add_tubes("nm", [(e.verts[0].co[:], e.verts[1].co[:]) for e in nm], MAGENTA, 0.6, pivot)
    turntable(pivot, "broken")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    before()
    after()
    broken()
