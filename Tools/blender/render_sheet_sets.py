# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""MADE pictures of an object on the A4 scan sheet, on a table, standing,
turned over or on its side. Not a real scan.

    blender -b --factory-startup -P Tools/blender/render_sheet_sets.py -- \
        --subject pony --stl P.stl --true-height-mm 75 --out-dir DIR \
        --under page1.png|page2.png|plain|nothing --elevations 15,40 [--turned-over|--on-its-side left|right] --name stand
"""
import json
import math
import os
import sys

import bpy
from mathutils import Matrix

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import other_subjects  # noqa: E402
import render_test_sets as base  # noqa: E402


def flat(name, size, centre, z, image=None, colour=(1, 1, 1, 1), noise=False):
    bpy.ops.mesh.primitive_plane_add(size=1, location=(centre[0], centre[1], z))
    plane = bpy.context.active_object
    plane.scale = (size[0], size[1], 1)
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nodes, links = mat.node_tree.nodes, mat.node_tree.links
    bsdf = nodes["Principled BSDF"]
    bsdf.inputs["Roughness"].default_value = 0.9
    bsdf.inputs["Base Color"].default_value = colour
    if image:
        tex = nodes.new("ShaderNodeTexImage")
        tex.image = bpy.data.images.load(os.path.abspath(image))
        links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
    if noise:   # a table with some grain
        tex = nodes.new("ShaderNodeTexNoise")
        tex.inputs["Scale"].default_value = 9
        tex.inputs["Detail"].default_value = 8
        ramp = nodes.new("ShaderNodeValToRGB")
        ramp.color_ramp.elements[0].color = (0.16, 0.08, 0.04, 1)
        ramp.color_ramp.elements[1].color = (0.55, 0.36, 0.2, 1)
        links.new(tex.outputs["Fac"], ramp.inputs["Fac"])
        links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
    plane.data.materials.append(mat)
    return plane


def main():
    parser = base.build_parser()
    parser.add_argument("--under", required=True)
    parser.add_argument("--elevations", required=True)
    parser.add_argument("--turned-over", action="store_true")
    parser.add_argument("--on-its-side", choices=["left", "right"])
    parser.add_argument("--turntable", action="store_true",
                        help="the camera, the lamps and the room stand still; the object turns on a plain round plate")
    parser.add_argument("--rise-to", type=float, help="one circle that climbs from the elevation given to this one")
    parser.add_argument("--other", choices=["carton", "vase", "chair"], help="use this made object, not --subject")
    parser.add_argument("--finish", choices=["speckle", "worn", "bare", "taped"], default="worn")
    parser.add_argument("--write-stl", help="also save the true shape")
    parser.add_argument("--name", required=True)
    parser.add_argument("--count", type=int, default=28)
    parser.add_argument("--distance", type=float, default=330)
    args = parser.parse_args(base.script_argv(sys.argv))
    if args.other:
        subject, size = other_subjects.load(args.other, args.finish)
        if args.write_stl:
            bpy.ops.object.select_all(action="DESELECT")
            subject.select_set(True)
            bpy.ops.wm.stl_export(filepath=os.path.abspath(args.write_stl), export_selected_objects=True, use_scene_unit=False)
    else:
        subject, size = base.load_subject(args)
    base.setup_lighting_and_render(args)
    if args.turned_over:   # over its x axis, and a little turned, as a hand would
        subject.rotation_euler = (math.pi, 0, math.radians(25))
        subject.location = (0, 0, size["z"])
    if args.on_its_side:
        subject.rotation_euler = (0, math.radians(90 if args.on_its_side == "left" else -90), math.radians(25))
        subject.location = (0, 0, size["x"] / 2)
        bpy.context.view_layer.update()   # its middle over the middle of the circle
        corners = [subject.matrix_world @ v.co for v in subject.data.vertices]
        for axis in (0, 1):
            values = [c[axis] for c in corners]
            subject.location[axis] -= (max(values) + min(values)) / 2
    # The object stands in the circle: page point (105, 147) is the origin.
    centre = (0.0, 147.0 - 297 / 2)
    still = []      # what stands still with the camera on a turntable
    if args.turntable:
        still = [flat("Table", (1500, 1500), (0, 0), -12, noise=True)]
        bpy.ops.mesh.primitive_cylinder_add(vertices=96, radius=75, depth=6, location=(0, 0, -3.05))
        plate = bpy.data.materials.new("Plate")
        plate.use_nodes = True
        plate.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.6, 0.6, 0.6, 1)
        bpy.context.active_object.data.materials.append(plate)
        still += [o for o in bpy.context.scene.objects if o.type == "LIGHT"]
    elif args.under != "nothing":
        flat("Table", (1500, 1500), (0, 0), -0.6, noise=True)
        flat("Paper", (210, 297), centre, -0.05, image=None if args.under == "plain" else args.under)
    out = os.path.join(args.out_dir, args.name)
    os.makedirs(out, exist_ok=True)
    scene = bpy.context.scene
    scene.render.image_settings.file_format = 'JPEG'
    scene.render.image_settings.quality = 93
    bpy.context.view_layer.update()
    shots = []
    rest = [(o, o.matrix_world.copy()) for o in still]
    for elevation in (float(v) for v in args.elevations.split(",")):
        for i in range(args.count):
            azimuth = 360 * i / args.count
            height = elevation if args.rise_to is None else elevation + (args.rise_to - elevation) * i / (args.count - 1)
            cam = base.add_camera("cam", (0, 0, size["z"] / 2), height, azimuth, args.distance)
            scene.camera = cam
            for obj, matrix in rest:
                obj.matrix_world = Matrix.Rotation(math.radians(azimuth), 4, "Z") @ matrix
            name = f"{args.name}_{int(elevation):02d}_{i:02d}.jpg"
            scene.render.filepath = os.path.join(out, name)
            bpy.ops.render.render(write_still=True)
            shots.append({"file": name, "elevation_deg": height, "azimuth_deg": azimuth})
            bpy.data.objects.remove(cam, do_unlink=True)
    with open(os.path.join(args.out_dir, args.name + ".json"), "w") as handle:
        json.dump({"synthetic": True, "true_size_mm": size, "shots": shots}, handle, indent=1)


main()
