"""Renders docs/curves.png from data sampled out of the real FeelKit modules.

The numbers come from `lune run tools/sample_curves` (the actual Spring, Shake
and Easing code); this script only draws them. Needs numpy and Pillow.

Usage, from the repository root:
    python tools/plot_curves.py [output.png]
"""
import csv
import io
import os
import shutil
import subprocess
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.dont_write_bytecode = True
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "docs", "curves.png")

BG = "#0B1424"
GRID = "#1C2740"
TEXT = "#93A0B8"
TITLE = "#F3F6FB"
BLUE = "#7AA7FF"
WHITE = "#F3F6FB"
DEEP = "#4C6A9E"
PALE = "#B9CCF2"
MID = "#5E86D6"

SS = 4            # supersampling factor for drawing
FINAL = 2         # output scale (2x)
W, H = 1200, 430  # logical size


def sample():
    lune = shutil.which("lune") or "lune"
    p = subprocess.run([lune, "run", "tools/sample_curves"], cwd=ROOT,
                       capture_output=True, text=True, check=True)
    series = {}
    for row in csv.DictReader(io.StringIO(p.stdout)):
        series.setdefault(row["series"], []).append((float(row["x"]), float(row["y"])))
    return {k: np.array(v) for k, v in series.items()}


def font(size, bold=False):
    names = ["segoeuib.ttf", "arialbd.ttf"] if bold else ["segoeui.ttf", "arial.ttf"]
    for name in names + ["DejaVuSans.ttf"]:
        for d in ["C:/Windows/Fonts", "/usr/share/fonts/truetype/dejavu"]:
            path = os.path.join(d, name)
            if os.path.exists(path):
                return ImageFont.truetype(path, size * SS)
    return ImageFont.load_default()


class Panel:
    def __init__(self, draw, box, xr, yr, title, xlabel, ylabel, xticks, yticks):
        self.d, self.box, self.xr, self.yr = draw, box, xr, yr
        x0, y0, x1, y1 = box
        f, ft = font(11), font(13, bold=True)
        draw.text((x0 * SS, (y0 - 34) * SS), title, font=ft, fill=TITLE)
        for t in xticks:
            px, _ = self.map(t, yr[0])
            draw.line([(px, y0 * SS), (px, y1 * SS)], fill=GRID, width=SS)
            draw.text((px, (y1 + 6) * SS), f"{t:g}", font=f, fill=TEXT, anchor="ma")
        for t in yticks:
            _, py = self.map(xr[0], t)
            draw.line([(x0 * SS, py), (x1 * SS, py)], fill=GRID, width=SS)
            draw.text(((x0 - 6) * SS, py), f"{t:g}", font=f, fill=TEXT, anchor="rm")
        draw.text((((x0 + x1) / 2) * SS, (y1 + 24) * SS), xlabel, font=f, fill=TEXT, anchor="ma")
        draw.text((x0 * SS, (y0 - 14) * SS), ylabel, font=f, fill=TEXT)

    def map(self, x, y):
        x0, y0, x1, y1 = self.box
        px = x0 + (x - self.xr[0]) / (self.xr[1] - self.xr[0]) * (x1 - x0)
        py = y1 - (y - self.yr[0]) / (self.yr[1] - self.yr[0]) * (y1 - y0)
        return px * SS, py * SS

    def line(self, data, color, width=2.0):
        pts = [self.map(x, y) for x, y in data]
        self.d.line(pts, fill=color, width=int(width * SS), joint="curve")

    def dots(self, data, color, r=2.6):
        for x, y in data:
            px, py = self.map(x, y)
            self.d.ellipse([px - r * SS, py - r * SS, px + r * SS, py + r * SS], outline=color,
                           width=int(1.3 * SS), fill=BG)

    def label(self, x, y, text, color):
        px, py = self.map(x, y)
        self.d.text((px, py), text, font=font(11), fill=color, anchor="lm")


def main():
    s = sample()
    img = Image.new("RGB", (W * SS, H * SS), BG)
    d = ImageDraw.Draw(img)

    top, bottom = 82, 370
    # 1. Spring
    p = Panel(d, (60, top, 400, bottom), (0, 2), (-0.8, 1.05),
              "Spring: released from 1, 1.5 Hz", "time (s)", "position",
              [0, 0.5, 1, 1.5, 2], [-0.5, 0, 0.5, 1])
    for zeta, color in [(2, DEEP), (1, MID), (0.4, BLUE), (0.15, WHITE)]:
        p.line(s[f"spring_{zeta:g}_144"], color)
    p.dots(s["spring_0.15_30"][::2], BLUE)
    p.label(0.88, 0.86, "damping 2 (over)", DEEP)
    p.label(0.88, 0.7, "damping 1 (critical)", MID)
    p.label(0.88, 0.54, "damping 0.4", BLUE)
    p.label(0.88, 0.38, "damping 0.15", WHITE)
    p.label(0.88, -0.62, "o  0.15 stepped at 30 fps", BLUE)

    # 2. Shake
    p = Panel(d, (470, top, 790, bottom), (0, 1.2), (-0.55, 0.55),
              "Shake: one full-trauma hit", "time (s)", "offset x (studs)",
              [0, 0.4, 0.8, 1.2], [-0.5, -0.25, 0, 0.25, 0.5])
    bound = s["shake_bound"]
    p.line(bound, DEEP, 1.4)
    p.line(np.column_stack([bound[:, 0], -bound[:, 1]]), DEEP, 1.4)
    p.line(s["shake_144"], WHITE, 1.8)
    p.dots(s["shake_30"], BLUE)
    p.label(0.62, 0.42, "144 fps", WHITE)
    p.label(0.62, 0.34, "o  30 fps", BLUE)
    p.label(0.62, 0.26, "bound: max * trauma^2", DEEP)

    # 3. Easing
    p = Panel(d, (860, top, 1160, bottom), (0, 1), (-0.1, 1.5),
              "Easing", "t", "progress",
              [0, 0.25, 0.5, 0.75, 1], [0, 0.5, 1, 1.5])
    curves = [("cubicInOut", DEEP), ("backOut", BLUE), ("elasticOut", WHITE), ("bounceOut", PALE)]
    for i, (name, color) in enumerate(curves):
        p.line(s[f"ease_{name}"], color, 1.8)
        p.label(0.6, 0.42 - i * 0.11, name, color)

    img = img.resize((W * FINAL, H * FINAL), Image.LANCZOS)
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    img.save(OUT, optimize=True)
    print(f"wrote {OUT} ({os.path.getsize(OUT) // 1024} KB, {img.size[0]}x{img.size[1]})")


if __name__ == "__main__":
    main()
