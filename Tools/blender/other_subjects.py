# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""Three made objects that are harder than the pony: a carton in one colour
with a small label, a round vase, and a chair with thin legs. In millimetres,
standing on z = 0. Each is one closed surface."""
import math

import bpy
import bmesh


def _solid(parts):
    """Join overlapping solids into one closed surface."""
    first = parts[0]
    for other in parts[1:]:
        mod = first.modifiers.new("Join", "BOOLEAN")
        mod.operation, mod.solver, mod.object = "UNION", "EXACT", other
        bpy.context.view_layer.objects.active = first
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.data.objects.remove(other, do_unlink=True)
    return first


def _box(size, centre):
    bpy.ops.mesh.primitive_cube_add(size=1, location=centre)
    obj = bpy.context.active_object
    obj.scale = size
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=True)
    return obj


def _rod(radius, a, b):
    from mathutils import Vector
    a, b = Vector(a), Vector(b)
    bpy.ops.mesh.primitive_cylinder_add(vertices=32, radius=radius, depth=(b - a).length, location=(a + b) / 2)
    obj = bpy.context.active_object
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = (b - a).to_track_quat("Z", "Y")
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return obj


def carton():
    obj = _box((90, 55, 70), (0, 0, 35))
    mod = obj.modifiers.new("Edge", "BEVEL")
    mod.width, mod.segments = 1.5, 3
    bpy.ops.object.modifier_apply(modifier=mod.name)
    return obj


def vase():
    outline = [(0, 0), (18, 0), (20, 1), (27, 14), (30, 28), (27, 44), (18, 58), (13, 68), (14, 76), (18, 82),
               (18, 84), (15, 84), (11, 76), (10, 68), (10, 60), (0, 60)]
    bm = bmesh.new()
    verts = [bm.verts.new((r, 0, z)) for r, z in outline]
    edges = [bm.edges.new(pair) for pair in zip(verts, verts[1:])]
    bmesh.ops.spin(bm, geom=verts + edges, cent=(0, 0, 0), axis=(0, 0, 1), angle=2 * math.pi, steps=96)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    mesh = bpy.data.meshes.new("Vase")
    bm.to_mesh(mesh)
    obj = bpy.data.objects.new("Vase", mesh)
    bpy.context.scene.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    for face in mesh.polygons:
        face.use_smooth = True
    return obj


def chair():
    parts = [_box((44, 42, 4), (0, 0, 38))]
    for x in (-19, 19):
        for y in (-18, 18):
            parts.append(_rod(1.5, (x, y, 0), (x, y, 38)))       # 3 mm legs
        parts.append(_rod(1.5, (x, 18, 36), (x, 20, 80)))
        parts.append(_rod(1.0, (x, -18, 14), (x, 18, 14)))       # 2 mm bars
    for z in (52, 64, 76):
        parts.append(_box((40, 2, 6), (0, 19.2, z)))
    return _solid(parts)


def paint(obj, colour, grain):
    """One colour. `grain`: faint wear a real thing has, 0 = none."""
    mat = bpy.data.materials.new("Paint")
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.75
    noise, ramp = nodes.new("ShaderNodeTexNoise"), nodes.new("ShaderNodeValToRGB")
    where = nodes.new("ShaderNodeTexCoord")
    links.new(where.outputs["Object"], noise.inputs["Vector"])
    noise.inputs["Scale"].default_value, noise.inputs["Detail"].default_value = 0.35, 8
    for element, k in zip(ramp.color_ramp.elements, (1 - grain, 1 + grain)):
        element.color = (*[min(1, c * k) for c in colour], 1)
    ramp.color_ramp.elements[0].position, ramp.color_ramp.elements[1].position = 0.35, 0.65
    links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    obj.data.materials.clear()
    obj.data.materials.append(mat)


def tape(obj):
    """Small pieces of white paper tape with pen marks, all over the object."""
    tree = obj.data.materials[0].node_tree
    nodes, links = tree.nodes, tree.links
    bsdf = nodes["Principled BSDF"]
    under = bsdf.inputs["Base Color"].links[0].from_socket
    where, cells, pen = nodes.new("ShaderNodeTexCoord"), nodes.new("ShaderNodeTexVoronoi"), nodes.new("ShaderNodeTexNoise")
    cells.inputs["Scale"].default_value = 1 / 22        # one piece about every 22 mm
    pen.inputs["Scale"].default_value, pen.inputs["Detail"].default_value = 0.35, 0
    for node in (cells, pen):
        links.new(where.outputs["Object"], node.inputs["Vector"])
    def less(socket, limit):
        node = nodes.new("ShaderNodeMath")
        node.operation, node.inputs[1].default_value = "LESS_THAN", limit
        links.new(socket, node.inputs[0])
        return node.outputs[0]
    def mix(factor, a, b):
        node = nodes.new("ShaderNodeMix")
        node.data_type = "RGBA"
        links.new(factor, node.inputs["Factor"])
        for name, value in (("A", a), ("B", b)):
            socket = next(i for i in node.inputs if i.name == name and i.type == "RGBA")
            if isinstance(value, tuple):
                socket.default_value = value
            else:
                links.new(value, socket)
        return next(o for o in node.outputs if o.type == "RGBA")
    marks = mix(less(pen.outputs["Fac"], 0.47), (0.8, 0.78, 0.7, 1), (0.03, 0.03, 0.05, 1))
    links.new(mix(less(cells.outputs["Distance"], 0.36), under, marks), bsdf.inputs["Base Color"])


def label(obj):
    """A small printed label on two sides, a hair above the surface."""
    for y, turn in ((-27.6, 0), (27.6, math.pi)):
        bpy.ops.object.text_add(location=(0, y, 38), rotation=(math.pi / 2, 0, turn))
        text = bpy.context.active_object
        text.data.body, text.data.size, text.data.align_x = "TEA No. 5", 11, "CENTER"
        mat = bpy.data.materials.new("Ink")
        mat.use_nodes = True
        mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.02, 0.05, 0.2, 1)
        text.data.materials.append(mat)
        text.parent = obj


def load(name, finish):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system, scene.unit_settings.scale_length = "METRIC", 0.001
    obj = {"carton": carton, "vase": vase, "chair": chair}[name]()
    if finish == "speckle":
        import render_test_sets
        obj.data.materials.clear()
        obj.data.materials.append(render_test_sets.make_speckle_material())
    else:
        colour = {"carton": (0.42, 0.27, 0.15), "vase": (0.25, 0.4, 0.42), "chair": (0.5, 0.3, 0.16)}[name]
        paint(obj, colour, 0.0 if finish == "bare" else 0.08)
        if finish == "taped":
            tape(obj)
        if name == "carton":
            label(obj)
    xs, ys, zs = zip(*[tuple(v.co) for v in obj.data.vertices])
    return obj, {"x": max(xs) - min(xs), "y": max(ys) - min(ys), "z": max(zs) - min(zs)}
