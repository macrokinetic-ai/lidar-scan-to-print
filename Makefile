# SPDX-License-Identifier: GPL-3.0-or-later
BLENDER ?= /Applications/Blender.app/Contents/MacOS/Blender
export BLENDER

.PHONY: test samples demo

test:
	tests/run_tests.sh

samples:
	"$(BLENDER)" -b --factory-startup -P samples/make_samples.py

demo:
	docs/make_demo.sh
