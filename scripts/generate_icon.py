#!/usr/bin/env python3
"""HelloHex app icon (original design): blue-to-violet orb, white chat bubble with a hexagon + voice wave."""
import math, os
from PIL import Image, ImageDraw, ImageFilter

S = 2048
OUT = os.path.join(os.path.dirname(__file__), "..", "App", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png")

a, b = (64, 140, 255), (139, 92, 246)
img = Image.new("RGB", (S, S))
px = img.load()
for y in range(S):
    for x in range(0, S):
        t = (x + y) / (2 * S)
        px[x, y] = tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))
img = img.convert("RGBA")
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([S * .05, S * .0, S * .75, S * .6], fill=(190, 230, 255, 110))
img = Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(200)))

d = ImageDraw.Draw(img)
# chat bubble
bx = [S * .16, S * .2, S * .84, S * .74]
d.rounded_rectangle(bx, int(S * .16), fill=(255, 255, 255, 255))
d.polygon([(S * .28, S * .7), (S * .24, S * .86), (S * .44, S * .72)], fill=(255, 255, 255, 255))
# hexagon outline
cx, cy, r = S * .5, S * .47, S * .19
pts = [(cx + r * math.cos(math.radians(60 * i - 90)), cy + r * math.sin(math.radians(60 * i - 90))) for i in range(6)]
d.line(pts + [pts[0], pts[1]], fill=(80, 110, 255, 255), width=int(S * .028), joint="curve")
# voice wave inside
bars = [0.25, 0.55, 0.9, 0.55, 0.25]
w = S * .03
for i, h in enumerate(bars):
    x = cx + (i - 2) * S * .055
    hh = r * .85 * h
    d.rounded_rectangle([x - w / 2, cy - hh / 2, x + w / 2, cy + hh / 2], int(w / 2), fill=(120, 90, 245, 255))

img = img.convert("RGB").resize((1024, 1024), Image.LANCZOS)
os.makedirs(os.path.dirname(OUT), exist_ok=True)
img.save(OUT, "PNG")
print("wrote", OUT)
