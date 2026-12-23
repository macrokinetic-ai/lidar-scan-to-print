# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""Front / side / back / underside views of original vs rebuilt, same light,
plus a cutaway (the mesh bisected at mid-depth) that shows the bottom edge -
the pictures job 2 point 3 asks for. One output image per view pair.

    blender -b --factory-startup -P Tools/blender/render_views.py -- \
        --original pony.stl --original-height-mm 75 \
        --rebuilt model.stl --rebuilt-up Z --rebuilt-yaw-deg 0 \
        --out-dir out/views-pony-good --res 1100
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
    p.add_argument("--rebuilt-up", choices=["Y", "Z"], default="Z")
    p.add_argument("--rebuilt-yaw-deg", type=float, default=0.0)
    p.add_argument("--out-dir", required=True)
    p.add_argument("--res", type=int, default=1100)
    args = p.parse_args(script_argv(sys.argv))

    import bpy
    import bmesh
    from mathutils import Vector

    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.length_unit = 'MILLIMETERS'
    scene.unit_settings.scale_length = 0.001

    def import_stl(path, name):
        before = set(o.name for o in scene.objects)
        bpy.ops.wm.stl_import(filepath=os.path.abspath(path))
        obj = [o for o in scene.objects if o.name not in before and o.type == 'MESH'][0]
        obj.name = name
        return obj

    def bbox(obj):
        corners = [obj.matrix_world @ v.co for v in obj.data.vertices]
        xs = [c.x for c in corners]; ys = [c.y for c in corners]; zs = [c.z for c in corners]
        return (min(xs), max(xs)), (min(ys), max(ys)), (min(zs), max(zs))

    original = import_stl(args.original, "original")
    rebuilt = import_stl(args.rebuilt, "rebuilt")

    bpy.context.view_layer.update()
    (x0, x1), (y0, y1), (z0, z1) = bbox(original)
    scale = args.original_height_mm / (z1 - z0)
    original.scale = (scale, scale, scale)

    if args.rebuilt_up == "Y":
        rebuilt.rotation_euler = (math.radians(90), 0, math.radians(args.rebuilt_yaw_deg))
    else:
        rebuilt.rotation_euler = (0, 0, math.radians(args.rebuilt_yaw_deg))

    bpy.ops.object.select_all(action='SELECT')
    bpy.context.view_layer.objects.active = original
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)

    # Both centred at origin, feet on z=0, placed side by side per view.
    bpy.context.view_layer.update()
    sizes = {}
    for obj in (original, rebuilt):
        (x0, x1), (y0, y1), (z0, z1) = bbox(obj)
        obj.location = (-(x0 + x1) / 2, -(y0 + y1) / 2, -z0)
        sizes[obj.name] = (x1 - x0, y1 - y0, z1 - z0)
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    # Strong-contrast materials, same light for both (job 2: "both objects
    # in the same light with enough contrast").
    def material(name, rgb):
        mat = bpy.data.materials.new(name)
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes["Principled BSDF"]
        bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
        bsdf.inputs["Roughness"].default_value = 0.5
        return mat
    original.data.materials.clear()
    original.data.materials.append(material("orig", (0.35, 0.45, 0.75)))
    rebuilt.data.materials.clear()
    rebuilt.data.materials.append(material("rebuilt", (0.85, 0.55, 0.25)))

    def add_sun(name, rot, strength, angle):
        light = bpy.data.lights.new(name, type='SUN')
        light.energy = strength
        light.angle = math.radians(angle)
        obj = bpy.data.objects.new(name, light)
        scene.collection.objects.link(obj)
        obj.rotation_euler = tuple(math.radians(d) for d in rot)
    add_sun("Key", (55, 0, -35), 3.5, 8)
    add_sun("Fill", (65, 0, 150), 1.6, 20)
    add_sun("Below", (205, 0, 30), 1.2, 20)

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.95, 0.95, 0.96, 1.0)
    bg.inputs["Strength"].default_value = 1.0

    available = {e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items}
    scene.render.engine = 'BLENDER_EEVEE_NEXT' if 'BLENDER_EEVEE_NEXT' in available else 'BLENDER_EEVEE'
    scene.render.resolution_x = args.res
    scene.render.resolution_y = int(args.res * 0.6)
    try:
        scene.eevee.taa_render_samples = 48
    except Exception:
        pass

    os.makedirs(args.out_dir, exist_ok=True)
    width = max(sizes["original"][0], sizes["original"][1],
                sizes["rebuilt"][0], sizes["rebuilt"][1])
    height = max(sizes["original"][2], sizes["rebuilt"][2])
    gap = width + 26.0
    original.location.x = -gap / 2
    rebuilt.location.x = gap / 2
    bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)

    cam_data = bpy.data.cameras.new("cam")
    cam_data.lens = 55
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    span = gap + width

    views = {
        # name: (azimuth deg, elevation deg)
        "front": (-90, 8),
        "side": (0, 8),
        "back": (90, 8),
        "underside": (-90, -55),
    }
    for name, (azimuth, elevation) in views.items():
        az = math.radians(azimuth)
        el = math.radians(elevation)
        distance = span * 1.9
        target = Vector((0, 0, height / 2))
        cam.location = (distance * math.cos(el) * math.cos(az),
                        distance * math.cos(el) * math.sin(az),
                        distance * math.sin(el) + target.z)
        direction = target - cam.location
        cam.rotation_mode = 'QUATERNION'
        cam.rotation_quaternion = direction.to_track_quat('-Z', 'Y')
        scene.render.filepath = os.path.join(args.out_dir, f"{name}.png")
        bpy.ops.render.render(write_still=True)

    # Cutaway: bisect both at their mid-depth plane (y=0), keep the front
    # half open so the bottom-edge profile and any inner skin shows.
    for obj in (original, rebuilt):
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        geometry = bm.verts[:] + bm.edges[:] + bm.faces[:]
        bmesh.ops.bisect_plane(bm, geom=geometry, dist=0.001,
                               plane_co=(0, 0, 0), plane_no=(0, 1, 0),
                               clear_inner=False, clear_outer=True)
        bm.to_mesh(obj.data)
        bm.free()
    az = math.radians(-90)
    el = math.radians(4)
    distance = span * 1.9
    target = Vector((0, 0, height / 2))
    cam.location = (distance * math.cos(el) * math.cos(az),
                    distance * math.cos(el) * math.sin(az),
                    distance * math.sin(el) + target.z)
    direction = target - cam.location
    cam.rotation_quaternion = direction.to_track_quat('-Z', 'Y')
    scene.render.filepath = os.path.join(args.out_dir, "cutaway.png")
    bpy.ops.render.render(write_still=True)
    print("wrote 5 views to", args.out_dir)


if __name__ == "__main__":
    try:
        import bpy  # noqa
    except ImportError:
        sys.exit("run with blender -b")
    main()
