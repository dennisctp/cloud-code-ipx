# Draws the app icon: a cloud with an X made of the code signs > and <. Run: python3 app/icon.py (needs Pillow)
import os
from PIL import Image, ImageDraw, ImageFilter
N = 2048; here = os.path.dirname(os.path.abspath(__file__))
top, low = (47, 156, 112), (13, 70, 50)
bg = Image.new('RGB', (1, N)); [bg.putpixel((0, y), tuple(round(a + (b - a) * y / N) for a, b in zip(top, low))) for y in range(N)]
bg = bg.resize((N, N))
cloud = Image.new('L', (N, N)); d = ImageDraw.Draw(cloud)
def ball(x, y, r): d.ellipse([x - r, y - r, x + r, y + r], fill=255)
ball(560, 1190, 330); ball(930, 850, 440); ball(1410, 1040, 350); ball(1520, 1210, 310)
d.rectangle([560, 1190, 1530, 1520], fill=255); d.rectangle([1500, 1000, 1700, 1220], fill=255)
shade = Image.new('L', (N, N)); shade.paste(cloud, (0, 50)); shade = shade.filter(ImageFilter.GaussianBlur(45)).point(lambda v: v * 0.35)
bg.paste((4, 34, 24), (0, 0), shade); bg.paste((248, 252, 250), (0, 0), cloud)
d = ImageDraw.Draw(bg)
def line(points, color, w=132):
    d.line(points, fill=color, width=w, joint='curve')
    for x, y in points: d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=color)
cx, cy, a, gap = 1035, 1150, 245, 72
line([(cx - gap - a, cy - a), (cx - gap, cy), (cx - gap - a, cy + a)], (20, 104, 74))
line([(cx + gap + a, cy - a), (cx + gap, cy), (cx + gap + a, cy + a)], (232, 138, 36))
for name, size in (('Icon@2x.png', 120), ('Icon@3x.png', 180)): bg.resize((size, size), Image.LANCZOS).save(os.path.join(here, name))
bg.resize((512, 512), Image.LANCZOS).save(os.path.join(here, 'logo.png'))
