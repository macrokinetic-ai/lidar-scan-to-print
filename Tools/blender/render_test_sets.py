# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""Render MADE (synthetic) photo sets to test the PhotogrammetrySession
pipeline, job file Part A. These are not real phone scans and never prove
the accuracy of a real phone scan - only that the pipeline (photos in,
checked and scaled mesh out) runs end to end. Say so everywhere: every
manifest.json has "synthetic": true and a plain-English warning, and every
set gets a README stamped the same way.

Usage (Blender 4.5 LTS or 5.x, background mode, no add-ons):

    blender -b --factory-startup -P Tools/blender/render_test_sets.py -- \
        --subject pony --stl /path/to/pony-v1-AB.stl --true-height-mm 75 \
        --set good --out-dir /Volumes/extendhd2/temp-3d/scan-to-print

    blender -b --factory-startup -P Tools/blender/render_test_sets.py -- \
        --subject box --box-mm 60,40,20 \
        --set good --out-dir /Volumes/extendhd2/temp-3d/scan-to-print

    # Bad sets (subject must be pony; box has no bad sets in this job):
    blender -b --factory-startup -P Tools/blender/render_test_sets.py -- \
        --subject pony --stl ... --true-height-mm 75 \
        --set missing-side --out-dir ...
    ... --set no-bottom   ...
    ... --set blurred     ...

Camera plan ("about 80 camera places in 3 rings plus the bottom"):
  ring A   28 shots, elevation +15 deg (just above the equator)
  ring B   28 shots, elevation +40 deg
  ring C   20 shots, elevation +65 deg (near the top, looking down)
  bottom    6 shots, looking up from underneath (elevation -75 deg)
  total    82 shots for a "good" set.

"missing-side" drops every shot whose azimuth falls in one 90 degree wedge,
from all three rings (not the bottom cluster) - one whole side was never
photographed, which is the common real failure (an overhang or a shelf
that was never walked around).
"no-bottom" drops the whole bottom cluster, nothing else - the underside
was skipped on purpose (job file Part A: "no bottom").
"blurred" renders the same 82 places as "good" but with the camera
deliberately defocused (shallow depth of field on the wrong plane), so the
images are soft, like a scan taken while the phone was moving too fast.
"""

import argparse
import json
import math
import os
import sys


def script_argv(argv):
    return argv[argv.index("--") + 1:] if "--" in argv else []


def build_parser():
    p = argparse.ArgumentParser()
    p.add_argument("--subject", choices=["pony", "box"], required=True)
    p.add_argument("--stl", help="input STL (required for --subject pony)")
    p.add_argument("--true-height-mm", type=float, default=75.0,
                    help="real height of the pony in mm (job file: 75 mm)")
    p.add_argument("--box-mm", default="60,40,20",
                    help="X,Y,Z size in mm for --subject box (job file: 60.00 x 40.00 x 20.00)")
    p.add_argument("--set", choices=["good", "missing-side", "no-bottom", "blurred", "lowcam"], default="good")
    p.add_argument("--dense", action="store_true",
                    help="double every ring's shot count (job 2: 'more pictures')")
    p.add_argument("--out-dir", required=True, help="renders go to <out-dir>/<subject>-<set>/")
    p.add_argument("--res", type=int, default=1200, help="square-ish render width in px")
    p.add_argument("--samples", type=int, default=32)
    return p


def make_speckle_material():
    """Multi-scale texture so photogrammetry can align the photos and match
    points. Two layers, both needed:

    - LARGE coloured patches (noise through a multi-colour ramp, patches a
      couple of cm across): unique landmarks, so image alignment can tell
      one part of the surface from another. A uniform fine speckle alone
      is statistically the same everywhere and PhotogrammetrySession's
      imageAlignment stage fails on it (tried: processError every time).
    - FINE speckle (a few mm): dense local detail for the dense
      reconstruction once alignment has succeeded.
    """
    import bpy
    mat = bpy.data.materials.new("Speckle")
    mat.use_nodes = True
    nodes = mat.node_tree.nodes
    links = mat.node_tree.links
    nodes.clear()
    out = nodes.new("ShaderNodeOutputMaterial")
    bsdf = nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.6
    tex_coord = nodes.new("ShaderNodeTexCoord")

    # Layer 1: Voronoi cells ~8 mm across, each a random flat colour -
    # strong, unique landmarks all over the surface.
    big_noise = nodes.new("ShaderNodeTexVoronoi")
    big_noise.inputs["Scale"].default_value = 0.12
    big_noise.inputs["Randomness"].default_value = 1.0

    # Layer 2: fine speckle, a couple of mm, darkens cells locally.
    fine_noise = nodes.new("ShaderNodeTexNoise")
    fine_noise.inputs["Scale"].default_value = 0.9
    fine_noise.inputs["Detail"].default_value = 5.0
    fine_range = nodes.new("ShaderNodeMapRange")  # 0..1 -> 0.55..1.1
    fine_range.inputs["To Min"].default_value = 0.55
    fine_range.inputs["To Max"].default_value = 1.1

    mix = nodes.new("ShaderNodeMix")
    mix.data_type = 'RGBA'
    mix.blend_type = 'MULTIPLY'

    # ShaderNodeMix has one "A"/"B"/"Result" socket per data type and
    # name-lookup returns the (hidden) float one, so pick by socket type.
    def socket(sockets, name, sock_type):
        for s in sockets:
            if s.name == name and s.type == sock_type:
                return s
        raise KeyError(f"{name}/{sock_type}")

    socket(mix.inputs, "Factor", 'VALUE').default_value = 1.0
    links.new(tex_coord.outputs["Object"], big_noise.inputs["Vector"])
    links.new(tex_coord.outputs["Object"], fine_noise.inputs["Vector"])
    links.new(fine_noise.outputs["Fac"], fine_range.inputs["Value"])
    links.new(big_noise.outputs["Color"], socket(mix.inputs, "A", 'RGBA'))
    links.new(fine_range.outputs["Result"], socket(mix.inputs, "B", 'RGBA'))
    links.new(socket(mix.outputs, "Result", 'RGBA'), bsdf.inputs["Base Color"])
    links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return mat


def load_subject(args):
    import bpy
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.unit_settings.system = 'METRIC'
    bpy.context.scene.unit_settings.length_unit = 'MILLIMETERS'
    # 1 Blender Unit = 1 mm for real here (not just the display label): a
    # bare `length_unit` change does not touch how physical calculations
    # (camera depth-of-field, in particular) interpret BU, which defaults
    # to meters and made "blurred" defocus either invisible or total fog
    # before this was set.
    bpy.context.scene.unit_settings.scale_length = 0.001

    if args.subject == "pony":
        if not args.stl or not os.path.isfile(args.stl):
            sys.exit("--stl is required and must exist for --subject pony")
        bpy.ops.wm.stl_import(filepath=args.stl)
        objs = [o for o in bpy.context.scene.objects if o.type == "MESH"]
        obj = objs[0]
        for o in objs[1:]:
            bpy.data.objects.remove(o, do_unlink=True)
        # The STL's own unit is unknown; scale so the tallest axis of the
        # bounding box equals --true-height-mm exactly. This is the "known
        # true size" the job file asks for: we set it, so we know it exactly.
        bpy.context.view_layer.update()
        corners = [obj.matrix_world @ v.co for v in obj.data.vertices]
        xs = [c.x for c in corners]; ys = [c.y for c in corners]; zs = [c.z for c in corners]
        height_now = max(zs) - min(zs)
        if height_now <= 1e-9:
            sys.exit("imported STL has no height")
        scale = (args.true_height_mm / height_now)
        obj.scale = (scale, scale, scale)
        bpy.ops.object.select_all(action='DESELECT')
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        # Recentre so the object's own centre sits at the origin, floor at Z=0.
        bpy.context.view_layer.update()
        corners = [obj.matrix_world @ v.co for v in obj.data.vertices]
        xs = [c.x for c in corners]; ys = [c.y for c in corners]; zs = [c.z for c in corners]
        cx, cy, minz = (max(xs) + min(xs)) / 2, (max(ys) + min(ys)) / 2, min(zs)
        obj.location = (-cx, -cy, -minz)
        bpy.ops.object.transform_apply(location=True, rotation=False, scale=False)
        true_size_mm = {"x": max(xs) - min(xs), "y": max(ys) - min(ys), "z": max(zs) - min(zs)}
    else:
        sx, sy, sz = (float(v) for v in args.box_mm.split(","))
        bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, 0))
        obj = bpy.context.active_object
        obj.scale = (sx, sy, sz)  # cube_add(size=1) is 1 BU across; 1 BU = 1 mm here
        obj.location = (0, 0, sz / 2.0)  # rest on the Z=0 floor, like the pony
        bpy.ops.object.transform_apply(location=True, rotation=False, scale=True)
        true_size_mm = {"x": sx, "y": sy, "z": sz}

    mat = make_speckle_material()
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    return obj, true_size_mm


def setup_lighting_and_render(args):
    import bpy
    scene = bpy.context.scene
    available_engines = {e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items}
    scene.render.engine = 'BLENDER_EEVEE_NEXT' if 'BLENDER_EEVEE_NEXT' in available_engines else 'BLENDER_EEVEE'
    scene.render.resolution_x = args.res
    scene.render.resolution_y = int(args.res * 0.75)
    scene.render.image_settings.file_format = 'PNG'
    scene.render.film_transparent = False
    try:
        scene.eevee.taa_render_samples = args.samples
    except Exception:
        pass
    # "blurred" renders the exact same places as "good" (see camera_plan());
    # the blur itself is applied afterwards by blur_images.py (plain Gaussian
    # blur via Pillow). Camera depth-of-field and Blender's in-compositor
    # blur were both tried here and dropped: DOF's blur amount depends on
    # scene scale/unit handling that was fiddly and unreliable at this
    # millimetre scale, and the compositor's node-group API changed enough
    # between Blender versions that hand-wiring it was not worth it next to
    # a two-line Pillow pass. See render_test_sets.sh for the full pipeline.

    world = bpy.data.worlds.new("World")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.35, 0.35, 0.37, 1.0)
    bg.inputs["Strength"].default_value = 1.2

    # Soft, even light: SUN lamps (irradiance is distance- and scale-
    # independent, unlike AREA lights, which are physically dim at our
    # millimetre scene scale) with a wide "Angle" for soft shadows - a
    # basic three-point rig, never one small hard light, so photogrammetry
    # does not fight moving specular highlights across photos.
    def add_sun(name, rot_euler_deg, strength, angle_deg):
        light_data = bpy.data.lights.new(name, type='SUN')
        light_data.energy = strength
        light_data.angle = math.radians(angle_deg)
        light_obj = bpy.data.objects.new(name, light_data)
        scene.collection.objects.link(light_obj)
        light_obj.rotation_euler = tuple(math.radians(d) for d in rot_euler_deg)
        return light_obj

    add_sun("KeyLight", (45, 0, -45), 3.2, 12)
    add_sun("FillLight", (60, 0, 135), 1.4, 20)
    add_sun("RimLight", (120, 0, 20), 1.2, 15)
    add_sun("BelowLight", (210, 0, 0), 0.8, 20)


def add_camera(name, target_mm, elevation_deg, azimuth_deg, distance_mm):
    """`target_mm` is a plain (x, y, z) tuple in millimetres."""
    import bpy
    from mathutils import Vector
    import math as m
    el = m.radians(elevation_deg)
    az = m.radians(azimuth_deg)
    x = distance_mm * m.cos(el) * m.cos(az)
    y = distance_mm * m.cos(el) * m.sin(az)
    z = distance_mm * m.sin(el) + target_mm[2]
    cam_data = bpy.data.cameras.new(name)
    cam_data.lens = 35
    cam_obj = bpy.data.objects.new(name, cam_data)
    bpy.context.scene.collection.objects.link(cam_obj)
    cam_obj.location = (x, y, z)
    direction = Vector(target_mm) - cam_obj.location
    cam_obj.rotation_mode = 'QUATERNION'
    cam_obj.rotation_quaternion = direction.to_track_quat('-Z', 'Y')
    return cam_obj


def camera_plan(true_size, set_name, dense=False):
    """Returns a list of (label, elevation_deg, azimuth_deg)."""
    cx = max(true_size["x"], true_size["y"], true_size["z"])
    distance = cx * 1.35 + 60  # mm: frame the object at roughly 55-65% of the image
    plan = []
    multiplier = 2 if dense else 1
    rings = [("ringA", 15, 28 * multiplier), ("ringB", 40, 28 * multiplier),
             ("ringC", 65, 20 * multiplier)]
    if set_name in ("lowcam", "lowcam-only-rings"):
        # Job 2, point 3: the original plan saw NOTHING between -75 and
        # +15 degrees, so the lower edge was guessed (and bulged ~2 mm).
        # Two full rings below the horizon close that gap.
        rings += [("ringD", -20, 24 * multiplier), ("ringE", -45, 18 * multiplier)]
    for ring_name, elevation, count in rings:
        for i in range(count):
            az = 360.0 * i / count
            plan.append((f"{ring_name}_{i:02d}", elevation, az, distance))
    bottom = [("bottom", -75, 360.0 * i / 6, distance * 0.85) for i in range(6)]
    plan.extend(bottom)

    if set_name == "missing-side":
        # Drop one 90-degree wedge from the two ring clusters (not bottom):
        # a whole side was never photographed.
        plan = [p for p in plan if not (p[0].startswith("ring") and 90.0 <= p[2] < 180.0)]
    elif set_name == "no-bottom":
        plan = [p for p in plan if p[0] != "bottom" and not p[0].startswith("bottom")]
    # "blurred", "good" and "lowcam" keep their full plan; blur is applied via focus, not by dropping shots.
    return plan, distance


def main():
    args = build_parser().parse_args(script_argv(sys.argv))
    import bpy

    obj, true_size = load_subject(args)
    setup_lighting_and_render(args)
    plan, distance = camera_plan(true_size, args.set, dense=args.dense)

    out_dir = os.path.join(args.out_dir, f"{args.subject}-{args.set}")
    os.makedirs(out_dir, exist_ok=True)
    scene = bpy.context.scene

    target = (0.0, 0.0, true_size["z"] / 2.0)

    manifest = {
        "synthetic": True,
        "warning": "MADE PICTURES: rendered in Blender, not a real phone scan. "
                   "Proves the pipeline runs end to end; never proves the "
                   "accuracy of a real LiDAR/phone scan.",
        "subject": args.subject,
        "set": args.set,
        "true_size_mm": true_size,
        "camera_count": len(plan),
        "renderer": scene.render.engine,
        "shots": [],
    }

    for i, (label, elevation, azimuth, dist) in enumerate(plan):
        cam = add_camera(f"cam_{label}", target, elevation, azimuth, dist)
        scene.camera = cam
        filename = f"{i:03d}_{label}.png"
        scene.render.filepath = os.path.join(out_dir, filename)
        bpy.ops.render.render(write_still=True)
        manifest["shots"].append({"file": filename, "elevation_deg": elevation,
                                  "azimuth_deg": azimuth, "distance_mm": dist})
        bpy.data.objects.remove(cam, do_unlink=True)

    with open(os.path.join(out_dir, "manifest.json"), "w") as fh:
        json.dump(manifest, fh, indent=2, sort_keys=True)
    with open(os.path.join(out_dir, "README.txt"), "w") as fh:
        fh.write(
            "SYNTHETIC TEST SET - NOT A REAL PHONE SCAN\n"
            "===========================================\n"
            f"Subject: {args.subject}   Set: {args.set}\n"
            f"True size (mm, exact because this is a rendered model): {true_size}\n"
            f"{len(plan)} images rendered in Blender with a procedural speckle\n"
            "material, from the camera plan in Tools/blender/render_test_sets.py.\n"
            "This proves the photo -> mesh -> check -> STL pipeline runs end to\n"
            "end. It does NOT prove the accuracy of a real LiDAR/phone scan: see\n"
            "BRIEF.md 'Proof before it is public' for that (real phone, real ruler).\n"
        )
    print(f"wrote {len(plan)} images + manifest.json to {out_dir}")


if __name__ == "__main__":
    try:
        import bpy  # noqa
    except ImportError:
        sys.exit("Run this with Blender: blender -b --factory-startup -P "
                 "Tools/blender/render_test_sets.py -- --help")
    main()
