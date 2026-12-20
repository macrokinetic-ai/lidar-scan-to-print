# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Benny Chan - MacroKinetic, London
"""Test suite. Runs inside Blender and starts Blender again for each case.

    blender -b --factory-startup --python-exit-code 1 -P tests/run_tests.py

or simply `make test BLENDER=/path/to/blender` / `tests/run_tests.sh`.
"""

import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest

import bpy

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SCRIPT = os.path.join(ROOT, "scan_to_print.py")
SAMPLES = os.path.join(ROOT, "samples")
BLENDER = bpy.app.binary_path

sys.dont_write_bytecode = True  # keep the repo clean
sys.path.insert(0, ROOT)
import scan_to_print as stp  # noqa: E402

# Demo calibration: bottom pole to top pole of the pawn = 80 mm.
DEMO_A, DEMO_B, DEMO_MM = "0,0,0", "0,0,0.0786", "80"
# Expected size of the cleaned demo part in mm (see samples/make_samples.py).
DEMO_DIMS = {"x": 32.38, "y": 32.51, "z": 80.00}


def sha256(path):
    with open(path, "rb") as fh:
        return hashlib.sha256(fh.read()).hexdigest()


def stl_bbox(path):
    """Read a binary STL. Returns (triangle_count, (dx, dy, dz))."""
    with open(path, "rb") as fh:
        data = fh.read()
    (count,) = struct.unpack_from("<I", data, 80)
    assert len(data) == 84 + 50 * count, "not a binary STL (size mismatch)"
    lo, hi = [float("inf")] * 3, [float("-inf")] * 3
    for t in range(count):
        vals = struct.unpack_from("<12f", data, 84 + 50 * t)
        for k in range(3):
            for axis in range(3):
                c = vals[3 + 3 * k + axis]
                lo[axis] = min(lo[axis], c)
                hi[axis] = max(hi[axis], c)
    return count, tuple(h - l for h, l in zip(hi, lo))


def run_tool(*args):
    cmd = [BLENDER, "-b", "--factory-startup", "--python-exit-code", "3",
           "-P", SCRIPT, "--"] + list(args)
    proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          universal_newlines=True, timeout=300)
    return proc.returncode, proc.stdout


class ScaleMath(unittest.TestCase):
    def test_factor_for_demo(self):
        f, d = stp.scale_factor((0, 0, 0), (0, 0, 0.0786), 80)
        self.assertAlmostEqual(d, 0.0786, places=12)
        self.assertAlmostEqual(f, 80 / 0.0786, places=9)

    def test_factor_diagonal(self):
        # 3-4-5 triangle: distance 5 units, 100 mm -> 20 mm per unit.
        f, d = stp.scale_factor((1, 1, 1), (4, 5, 1), 100)
        self.assertAlmostEqual(d, 5.0)
        self.assertAlmostEqual(f, 20.0)

    def test_point_order_does_not_matter(self):
        self.assertEqual(stp.scale_factor((0, 0, 0), (0, 2, 0), 50),
                         stp.scale_factor((0, 2, 0), (0, 0, 0), 50))

    def test_rejects_same_point(self):
        with self.assertRaises(ValueError):
            stp.scale_factor((1, 2, 3), (1, 2, 3), 10)

    def test_rejects_bad_length(self):
        for bad in (0, -5, float("nan"), float("inf")):
            with self.assertRaises(ValueError):
                stp.scale_factor((0, 0, 0), (1, 0, 0), bad)

    def test_parse_point(self):
        self.assertEqual(stp.parse_point("1, -2.5,3e-2"), (1.0, -2.5, 0.03))
        for bad in ("1,2", "1,2,3,4", "a,b,c", "1,nan,2"):
            with self.assertRaises(ValueError):
                stp.parse_point(bad)


class Samples(unittest.TestCase):
    def test_samples_are_reproducible(self):
        sys.path.insert(0, SAMPLES)
        import make_samples
        tmp = tempfile.mkdtemp(prefix="samples-")
        try:
            make_samples.HERE = tmp
            make_samples.make_demo()
            make_samples.make_broken()
            make_samples.make_points()
            for name in ("demo.obj", "broken.obj", "points.obj"):
                self.assertEqual(sha256(os.path.join(tmp, name)), sha256(os.path.join(SAMPLES, name)),
                                 "%s differs from make_samples.py output" % name)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


class Pipeline(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="scan2print-")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def out(self, name):
        return os.path.join(self.tmp, name)

    def load(self, name):
        with open(self.out(name), encoding="utf-8") as fh:
            return json.load(fh)

    def test_demo_passes_with_mm_dimensions(self):
        src = os.path.join(SAMPLES, "demo.obj")
        before = sha256(src)
        code, log = run_tool("--input", src, "--output", self.out("demo.stl"), "--largest-part",
                             "--measure-a", DEMO_A, "--measure-b", DEMO_B, "--known-mm", DEMO_MM,
                             "--report", self.out("demo.json"))
        self.assertEqual(code, 0, log)
        self.assertIn("RESULT          PASS", log)
        self.assertEqual(sha256(src), before, "input OBJ was modified")
        rep = self.load("demo.json")
        self.assertEqual(rep["status"], "PASS")
        self.assertTrue(rep["input_unchanged"])
        self.assertEqual(rep["input_sha256"], before)
        self.assertEqual(rep["boundary_edges"], 0)
        self.assertEqual(rep["non_manifold_edges"], 0)
        self.assertGreater(rep["cleanup"]["merged_vertices"], 0)
        self.assertGreater(rep["cleanup"]["loose_edges_removed"], 0)
        self.assertGreater(rep["cleanup"]["parts_removed"], 0)
        self.assertLess(rep["after"]["vertices"], rep["before"]["vertices"])
        self.assertAlmostEqual(rep["calibration"]["scale_factor"], 80 / 0.0786, places=6)
        self.assertGreater(rep["volume_mm3"], 0)
        self.assertEqual(rep["warnings"], [])
        count, dims = stl_bbox(self.out("demo.stl"))
        self.assertEqual(count, rep["after"]["faces"])
        for axis, size in zip("xyz", dims):
            self.assertAlmostEqual(size, DEMO_DIMS[axis], delta=0.05 if axis != "z" else 0.01,
                                   msg="STL %s size %.3f mm" % (axis, size))
            self.assertAlmostEqual(size, rep["dimensions_mm"][axis], delta=0.001)

    def test_object_with_part_threshold(self):
        src = os.path.join(SAMPLES, "demo.obj")
        common = ["--input", src, "--object", "scan",
                  "--measure-a", DEMO_A, "--measure-b", DEMO_B, "--known-mm", DEMO_MM]
        # Keeping every part keeps the open floor fragment and specks: FAIL.
        code, log = run_tool(*common, "--output", self.out("a.stl"), "--report", self.out("a.json"))
        self.assertEqual(code, 1, log)
        self.assertFalse(os.path.exists(self.out("a.stl")))
        # Dropping parts under 50 faces leaves just the figure: PASS.
        code, log = run_tool(*common, "--min-part-faces", "50", "--output", self.out("b.stl"),
                             "--report", self.out("b.json"))
        self.assertEqual(code, 0, log)
        self.assertEqual(self.load("b.json")["cleanup"]["parts_removed"], 8)
        self.assertAlmostEqual(stl_bbox(self.out("b.stl"))[1][2], 80.0, delta=0.01)

    def test_broken_fails_without_stl(self):
        src = os.path.join(SAMPLES, "broken.obj")
        before = sha256(src)
        stale = self.out("broken.stl")
        with open(stale, "wb") as fh:  # an old STL from an earlier run must not survive
            fh.write(b"old")
        code, log = run_tool("--input", src, "--output", stale, "--largest-part",
                             "--measure-a", DEMO_A, "--measure-b", DEMO_B, "--known-mm", DEMO_MM,
                             "--report", self.out("broken.json"))
        self.assertEqual(code, 1, log)
        self.assertIn("RESULT          FAIL", log)
        self.assertFalse(os.path.exists(stale), "STL must not exist after FAIL")
        self.assertEqual(sha256(src), before)
        rep = self.load("broken.json")
        self.assertEqual(rep["status"], "FAIL")
        self.assertIsNone(rep["output"])
        self.assertGreater(rep["boundary_edges"], 0)
        self.assertGreater(rep["non_manifold_edges"], 0)
        self.assertIsNone(rep["volume_mm3"])

    def test_points_only_rejected(self):
        src = os.path.join(SAMPLES, "points.obj")
        before = sha256(src)
        code, log = run_tool("--input", src, "--output", self.out("p.stl"), "--largest-part",
                             "--measure-a", DEMO_A, "--measure-b", DEMO_B, "--known-mm", DEMO_MM,
                             "--report", self.out("p.json"))
        self.assertEqual(code, 2, log)
        self.assertIn("no faces", log)
        self.assertFalse(os.path.exists(self.out("p.stl")))
        self.assertEqual(sha256(src), before)
        self.assertEqual(self.load("p.json")["status"], "ERROR")

    def test_unknown_object_and_bad_args(self):
        src = os.path.join(SAMPLES, "demo.obj")
        code, log = run_tool("--input", src, "--output", self.out("x.stl"), "--object", "nope",
                             "--measure-a", DEMO_A, "--measure-b", DEMO_B, "--known-mm", DEMO_MM)
        self.assertEqual(code, 2, log)
        self.assertIn("no object named 'nope'", log)
        code, log = run_tool("--input", src, "--output", self.out("x.stl"), "--largest-part",
                             "--measure-a", DEMO_A, "--measure-b", DEMO_A, "--known-mm", DEMO_MM)
        self.assertEqual(code, 2, log)
        self.assertIn("same point", log)
        code, log = run_tool("--input", src, "--output", src, "--largest-part",
                             "--measure-a", DEMO_A, "--measure-b", DEMO_B, "--known-mm", DEMO_MM)
        self.assertEqual(code, 2, log)
        self.assertFalse(os.path.exists(self.out("x.stl")))

    def test_warns_when_points_are_off_the_mesh(self):
        # OBJ-file coordinates (Y up) instead of Blender coordinates (Z up).
        code, log = run_tool("--input", os.path.join(SAMPLES, "demo.obj"),
                             "--output", self.out("w.stl"), "--largest-part",
                             "--measure-a", "0,0,0", "--measure-b", "0,0.0786,0",
                             "--known-mm", DEMO_MM, "--report", self.out("w.json"))
        self.assertEqual(code, 0, log)
        self.assertEqual(len(self.load("w.json")["warnings"]), 1)


if __name__ == "__main__":
    print("Blender under test:", bpy.app.version_string, BLENDER)
    result = unittest.TextTestRunner(verbosity=2).run(
        unittest.defaultTestLoader.loadTestsFromModule(sys.modules[__name__]))
    sys.exit(0 if result.wasSuccessful() else 1)
