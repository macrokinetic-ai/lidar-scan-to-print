# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 MacroKinetic MediaTech Limited
"""The A4 scan sheet, as pictures for tests. Page 1: object standing
(circle 1). Page 2: object lying down (circles 2 and 3). Millimetres,
origin top left, y down. The layout is fixed: sheets are in use, and
Sources/ScanToPrintCore/ScanSheet.swift holds the same marks. The pattern
also fills the circle: on a blank middle the engine rebuilt the paper as a
bump joined to the feet.

    python3 Tools/scan_sheet.py OUT_DIR      # needs opencv-python, numpy
"""
import math
import random
import sys

PAGE = (210.0, 297.0)
MARK = 24.0
CENTRES = [(25, 38), (78, 38), (132, 38), (185, 38), (25, 256), (78, 256), (132, 256), (185, 256),
           (25, 92), (185, 92), (25, 147), (185, 147), (25, 202), (185, 202)]
FIRST_ID = {1: 0, 2: 20}
SEED = {1: 11, 2: 77}
OBJECT = (105.0, 147.0, 55.0)   # centre and radius of the circle for the object
CHECK_LINE = ((10, 280), (110, 280))


def pattern(page):
    rnd, placed, shapes = random.Random(SEED[page]), [], []
    for size, tries in ((7.0, 900), (4.5, 2500), (2.6, 6000), (1.5, 6000)):
        for _ in range(tries):
            r = size * rnd.uniform(0.75, 1.15)
            x, y = rnd.uniform(10 + r, 200 - r), rnd.uniform(23 + r, 271 - r)
            half = 12 + 3 + r
            if any(abs(x - a) < half and abs(y - b) < half for a, b in CENTRES):
                continue
            if any(math.hypot(x - a, y - b) < r + q + 0.7 for a, b, q in placed):
                continue
            n, turn = rnd.randint(3, 7), rnd.uniform(0, 6.28)
            shapes.append([(x + r * rnd.uniform(0.6, 1) * math.cos(turn + 6.2832 * i / n),
                            y + r * rnd.uniform(0.6, 1) * math.sin(turn + 6.2832 * i / n)) for i in range(n)])
            placed.append((x, y, r))
    return shapes


def draw(page, px=10):
    import cv2
    import numpy as np
    image = np.full((int(PAGE[1] * px), int(PAGE[0] * px)), 255, np.uint8)
    for shape in pattern(page):
        cv2.fillPoly(image, [np.round(np.array(shape) * px).astype(np.int32)], 0, cv2.LINE_AA)
    marks = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_50)
    size = int(MARK * px)
    for i, (x, y) in enumerate(CENTRES):
        left, top = int((x - MARK / 2) * px), int((y - MARK / 2) * px)
        image[top:top + size, left:left + size] = cv2.aruco.generateImageMarker(marks, FIRST_ID[page] + i, size)
    cv2.circle(image, (int(OBJECT[0] * px), int(OBJECT[1] * px)), int(OBJECT[2] * px), 0, max(1, px // 2), cv2.LINE_AA)
    (x0, y0), (x1, y1) = CHECK_LINE
    cv2.line(image, (x0 * px, y0 * px), (x1 * px, y1 * px), 0, max(1, px // 2))
    return image


if __name__ == "__main__":
    import cv2
    for page in (1, 2):
        cv2.imwrite(f"{sys.argv[1]}/page{page}.png", draw(page))
