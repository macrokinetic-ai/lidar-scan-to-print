# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""Side-by-side render: the original model beside the rebuilt one, for the
job report.

    blender -b --factory-startup -P Tools/blender/render_comparison.py -- \
        --original pony-v1-AB.stl --original-height-mm 75 \
        --rebuilt out/pony-good-closed/model.stl --rebuilt-up Y \
        --out comparison.png
"""
import argparse
import math
import os
import sys


def script_argv(argv):
    return argv[argv.index("--") + 1:] if "--" in argv else []


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--original", required=True)
    p.add_argument("--original-height-mm", type=float, default=75.0)
    p.add_argument("--rebuilt", required=True)
    p.add_argument("--rebuilt-up", choices=["Y", "Z"], default="Y",
                    help="PhotogrammetrySession writes Y-up; our STL keeps that")
    p.add_argument("--rebuilt-yaw-deg", type=float, default=0.0,
                    help="extra spin about Z to face the rebuilt model the same way")
    p.add_argument("--out", required=True)
    p.add_argument("--res", type=int, default=1600)
    args = p.parse_args(script_argv(sys.argv))

    import bpy

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.length_unit = 'MILLIMETERS'
    scene.unit_settings.scale_length = 0.001

    def import_stl(path, name):
        before = set(o.name for o in scene.objects)
        bpy.ops.wm.stl_import(filepath=path)
        new = [o for o in scene.objects if o.name not in before and o.type == 'MESH']
        obj = new[0]
        obj.name = name
        return obj

    original = import_stl(os.path.abspath(args.original), "original")
    rebuilt = import_stl(os.path.abspath(args.rebuilt), "rebuilt")

    # Original: scale so its height is the known true height (Z up already).
    bpy.context.view_layer.update()
    def bbox_mm(obj):
        corners = [obj.matrix_world @ v.co for v in obj.data.vertices]
        xs = [c.x for c in corners]; ys = [c.y for c in corners]; zs = [c.z for c in corners]
        return (min(xs), max(xs)), (min(ys), max(ys)), (min(zs), max(zs))

    (ox0, ox1), (oy0, oy1), (oz0, oz1) = bbox_mm(original)
    scale = args.original_height_mm / max(1e-9, (oz1 - oz0))
    original.scale = (scale, scale, scale)

    # Rebuilt STL is already in millimetres; stand it up if it is Y-up.
    if args.rebuilt_up == "Y":
        rebuilt.rotation_euler = (math.radians(90), 0, math.radians(args.rebuilt_yaw_deg))
    else:
        rebuilt.rotation_euler = (0, 0, math.radians(args.rebuilt_yaw_deg))

    bpy.ops.object.select_all(action='SELECT')
    bpy.context.view_layer.objects.active = original
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Floor both at Z=0 and set them side by side, 30 mm apart.
    bpy.context.view_layer.update()
    for obj, side in ((original, -1), (rebuilt, +1)):
        (x0, x1), (y0, y1), (z0, z1) = bbox_mm(obj)
        width = x1 - x0
        obj.location = (side * (width / 2 + 15) - (x0 + x1) / 2,
                        -(y0 + y1) / 2, -z0)
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    # Neutral grey materials; the rebuilt one slightly warm so they differ.
    def grey(name, rgb):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes["Principled BSDF"]
        bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
        bsdf.inputs["Roughness"].default_value = 0.6
        return mat
    original.data.materials.clear(); original.data.materials.append(grey("orig", (0.65, 0.68, 0.72)))
    rebuilt.data.materials.clear(); rebuilt.data.materials.append(grey("rebuilt", (0.78, 0.66, 0.54)))

    # Lights + camera.
    def add_sun(name, rot, strength, angle):
        light = bpy.data.lights.new(name, type='SUN')
        light.energy = strength
        light.angle = math.radians(angle)
        obj = bpy.data.objects.new(name, light)
        scene.collection.objects.link(obj)
        obj.rotation_euler = tuple(math.radians(d) for d in rot)
    add_sun("Key", (50, 0, -40), 3.0, 10)
    add_sun("Fill", (60, 0, 140), 1.5, 20)
    add_sun("Rim", (120, 0, 20), 1.0, 15)

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.92, 0.92, 0.93, 1.0)
    bg.inputs["Strength"].default_value = 1.0

    bpy.context.view_layer.update()
    all_x, all_y, all_z = [], [], []
    for obj in (original, rebuilt):
        (x0, x1), (y0, y1), (z0, z1) = bbox_mm(obj)
        all_x += [x0, x1]; all_y += [y0, y1]; all_z += [z0, z1]
    spanned = max(max(all_x) - min(all_x), max(all_z) - min(all_z))
    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = 50
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    from mathutils import Vector
    target = Vector((0, 0, (max(all_z)) / 2))
    cam.location = (0, -spanned * 2.1, target.z + spanned * 0.35)
    direction = target - cam.location
    cam.rotation_mode = 'QUATERNION'
    cam.rotation_quaternion = direction.to_track_quat('-Z', 'Y')
    scene.camera = cam

    available = {e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items}
    scene.render.engine = 'BLENDER_EEVEE_NEXT' if 'BLENDER_EEVEE_NEXT' in available else 'BLENDER_EEVEE'
    scene.render.resolution_x = args.res
    scene.render.resolution_y = int(args.res * 0.62)
    try:
        scene.eevee.taa_render_samples = 48
    except Exception:
        pass
    scene.render.filepath = os.path.abspath(args.out)
    bpy.ops.render.render(write_still=True)
    print("wrote", args.out)


if __name__ == "__main__":
    try:
        import bpy  # noqa
    except ImportError:
        sys.exit("run with blender -b")
    main()
