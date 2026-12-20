#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Run the test suite with Blender in background mode.
# Usage: tests/run_tests.sh            (uses $BLENDER or the macOS default)
#        BLENDER=/path/to/blender tests/run_tests.sh
set -eu
BLENDER="${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}"
HERE="$(cd "$(dirname "$0")" && pwd)"
if [ ! -x "$BLENDER" ] && ! command -v "$BLENDER" >/dev/null 2>&1; then
    echo "Blender not found at '$BLENDER'. Set BLENDER=/path/to/blender." >&2
    exit 2
fi
exec "$BLENDER" -b --factory-startup --python-exit-code 1 -P "$HERE/run_tests.py"
