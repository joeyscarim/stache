#!/usr/bin/env python3
"""Draw Stache's app icon: a cyclops with its eye cut off at the top, a
nose, and a mustache below it.

Writes docs/app-icon.svg, then renders every size the AppIcon set needs,
plus docs/app-icon.png for the README, with rsvg-convert (brew install librsvg).

    python3 scripts/app-icon.py            # flipped brow: a horseshoe stache
    python3 scripts/app-icon.py handlebar  # brow as is: tips curl up
"""

import json
import math
import random
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SVG_OUT = ROOT / "docs" / "app-icon.svg"
ICONSET = ROOT / "Stache" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"

STYLE = sys.argv[1] if len(sys.argv) > 1 else "horseshoe"

BG_TOP, BG_BOTTOM = "#335a8c", "#172a45"
SKIN = "#dfb08a"
MOLE = "#7a4a30"
NOSE = "#cd9670"
BROW = ["#3d2316", "#6b4a35", "#977254"]  # front (darkest) to back
IRIS, PUPIL = "#3b8fdb", "#111827"

rng = random.Random(7)


def bezier(p0, p1, p2, p3, n=24):
    pts = []
    for i in range(n + 1):
        t = i / n
        u = 1 - t
        pts.append((
            u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
            u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
        ))
    return pts


def line(a, b, n=8):
    return [(a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n) for i in range(n + 1)]


def mirror(pts):
    return [(1024 - x, y) for x, y in reversed(pts)]


# The brow band, drawn in the same 1024 space as Unibrow's logo: tips up at
# the sides, a V in the middle. Each band is this shape, shifted down.
BAND = (
    "M 140,252 H 200 V 262 C 200,315 225,330 290,330 H 380 "
    "C 450,330 490,350 512,410 C 534,350 574,330 644,330 H 734 "
    "C 799,330 824,315 824,262 V 252 H 884 V 285 "
    "C 884,350 850,390 760,390 H 650 C 590,390 540,410 512,470 "
    "C 484,410 434,390 374,390 H 264 C 174,390 140,350 140,285 Z"
)
STEP = 55
# The back band trades its V for a stem (the nose end once flipped).
BACK_BAND = (
    f"M 140,{252 + 2 * STEP} H 200 V {262 + 2 * STEP} "
    f"C 200,{315 + 2 * STEP} 225,{330 + 2 * STEP} 290,{330 + 2 * STEP} H 380 "
    f"C 450,{330 + 2 * STEP} 490,{350 + 2 * STEP} 512,{410 + 2 * STEP} "
    f"C 534,{350 + 2 * STEP} 574,{330 + 2 * STEP} 644,{330 + 2 * STEP} H 734 "
    f"C 799,{330 + 2 * STEP} 824,{315 + 2 * STEP} 824,{262 + 2 * STEP} V {252 + 2 * STEP} H 884 V {285 + 2 * STEP} "
    f"C 884,{350 + 2 * STEP} 850,{390 + 2 * STEP} 760,{390 + 2 * STEP} H 650 "
    f"C 590,{390 + 2 * STEP} 543,{410 + 2 * STEP} 543,{455 + 2 * STEP} V 600 H 481 V {455 + 2 * STEP} "
    f"C 481,{410 + 2 * STEP} 434,{390 + 2 * STEP} 374,{390 + 2 * STEP} H 264 "
    f"C 174,{390 + 2 * STEP} 140,{350 + 2 * STEP} 140,{285 + 2 * STEP} Z"
)

# Edges that get fur: the front band's outer edge and the back band's.
front_edge = (
    line((143, 252), (197, 252), 4)
    + bezier((200, 268), (200, 315), (225, 330), (290, 330), 10)[1:]
    + line((290, 330), (380, 330), 6)[1:]
    + bezier((380, 330), (450, 330), (490, 350), (508, 400), 14)[1:]
)
front_edge = front_edge + mirror(front_edge)
back_edge = (
    bezier((140, 285 + 2 * STEP), (140, 350 + 2 * STEP), (174, 390 + 2 * STEP), (264, 390 + 2 * STEP), 12)[1:]
    + line((264, 390 + 2 * STEP), (374, 390 + 2 * STEP), 7)[1:]
    + bezier((374, 390 + 2 * STEP), (434, 390 + 2 * STEP), (478, 410 + 2 * STEP), (480, 440 + 2 * STEP), 8)[1:-1]
)
back_edge = back_edge + mirror(back_edge)


def fur(pts, outward, color, length=(10, 22), width=5.5):
    """Short strands along an edge; outward is +1 for up, -1 for down."""
    out = []
    for i, (x, y) in enumerate(pts):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, len(pts) - 1)]
        tx, ty = b[0] - a[0], b[1] - a[1]
        d = math.hypot(tx, ty) or 1
        nx, ny = ty / d, -tx / d  # left normal: points up while walking right
        if (ny < 0) != (outward > 0):
            nx, ny = -nx, -ny
        # Lean the strands a little away from the middle, like combed hair.
        lean = (x - 512) / 512 * 0.35 + rng.uniform(-0.18, 0.18)
        c, s = math.cos(lean), math.sin(lean)
        nx, ny = nx * c - ny * s * outward, nx * s * outward + ny * c
        L = rng.uniform(*length)
        x0, y0 = x - nx * 6, y - ny * 6
        out.append(
            f'<line x1="{x0:.1f}" y1="{y0:.1f}" x2="{x + nx * L:.1f}" y2="{y + ny * L:.1f}" '
            f'stroke="{color}" stroke-width="{width}" stroke-linecap="round"/>'
        )
    return "\n      ".join(out)


brow = f"""
      <path d="{BACK_BAND}" fill="{BROW[2]}"/>
      {fur(back_edge, -1, BROW[2])}
      <path d="{BAND}" transform="translate(0 {STEP})" fill="{BROW[1]}"/>
      <path d="{BAND}" fill="{BROW[0]}"/>
      {fur(front_edge, +1, BROW[0])}"""

# Scale the brow into the face. Flipped, the dark fringe hangs at the bottom
# and the stem rises toward the eye like a nose.
S = 0.85
if STYLE == "handlebar":
    stache_tf = f"translate(512 620) scale({S}) translate(-512 -425)"
else:
    # Flipped: the dark fringe hangs at the bottom and the stem tucks up
    # under the nose.
    stache_tf = f"translate(512 612) scale({S} -{S}) translate(-512 -425)"

face = f"""
    <rect width="1024" height="1024" fill="url(#bg)"/>
    <!-- Head: runs off the top edge and flares out toward the bottom -->
    <path d="M 84,-20 L 940,-20 C 948,420 956,780 1044,1044
             L -20,1044 C 68,780 76,420 84,-20 Z" fill="{SKIN}"/>
    <!-- Eye, cut off by the top edge -->
    <circle cx="512" cy="-50" r="310" fill="#fff"/>
    <circle cx="512" cy="16" r="174" fill="{IRIS}"/>
    <circle cx="512" cy="38" r="96" fill="{PUPIL}"/>
    <circle cx="548" cy="78" r="25" fill="#fff"/>
    <!-- Freckles -->
    <ellipse cx="250" cy="420" rx="15" ry="13" fill="{MOLE}"/>
    <ellipse cx="806" cy="830" rx="15" ry="13" fill="{MOLE}"/>
    <ellipse cx="844" cy="802" rx="10" ry="9" fill="{MOLE}"/>
    <ellipse cx="832" cy="860" rx="8" ry="7" fill="{MOLE}"/>
    <!-- Stache -->
    <g transform="{stache_tf}">{brow}
    </g>
    <!-- Nose: one flat, rounded wedge, drawn over the top of the stache -->
    <path d="M 512,284 C 532,284 542,302 550,330 L 600,474 C 610,504 594,518 562,518
             L 462,518 C 430,518 414,504 424,474 L 474,330 C 482,302 492,284 512,284 Z"
          fill="{NOSE}"/>"""

# macOS icon grid: an 824pt rounded square inside the 1024 canvas.
svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="{BG_TOP}"/>
      <stop offset="1" stop-color="{BG_BOTTOM}"/>
    </linearGradient>
    <clipPath id="squircle">
      <rect x="100" y="100" width="824" height="824" rx="185" ry="185"/>
    </clipPath>
    <filter id="shadow" x="-20%" y="-20%" width="140%" height="140%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="10"/>
      <feOffset dy="10"/>
      <feComponentTransfer><feFuncA type="linear" slope="0.3"/></feComponentTransfer>
    </filter>
  </defs>
  <rect x="100" y="100" width="824" height="824" rx="185" ry="185" filter="url(#shadow)"/>
  <g clip-path="url(#squircle)">
    <g transform="translate(100 100) scale({824 / 1024})">{face}
    </g>
  </g>
</svg>
"""

SVG_OUT.parent.mkdir(parents=True, exist_ok=True)
SVG_OUT.write_text(svg)

images = []
for pt in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        px = pt * scale
        name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
        subprocess.run(
            ["rsvg-convert", "-w", str(px), "-h", str(px), "-o", str(ICONSET / name), str(SVG_OUT)],
            check=True,
        )
        images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{pt}x{pt}"})

# The README shows the 512px render.
subprocess.run(
    ["rsvg-convert", "-w", "512", "-h", "512", "-o", str(ROOT / "docs" / "app-icon.png"), str(SVG_OUT)],
    check=True,
)

(ICONSET / "Contents.json").write_text(
    json.dumps({"images": images, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n"
)
print(f"Wrote {SVG_OUT.relative_to(ROOT)} and {len(images)} PNGs ({STYLE})")
