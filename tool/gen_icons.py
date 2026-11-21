"""Genera los iconos Android a partir de tool/icon_source.jpg."""
import os
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "android_res")
src = Image.open(os.path.join(HERE, "icon_source.jpg")).convert("RGB")
side = min(src.size)
src = src.crop((0, 0, side, side))

def legacy(size):
    im = src.resize((size, size), Image.LANCZOS).convert("RGBA")
    mask = Image.new("L", (size * 4, size * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size * 4 - 1, size * 4 - 1], radius=int(size * 4 * .22), fill=255)
    im.putalpha(mask.resize((size, size), Image.LANCZOS))
    return im

def foreground(size):
    return src.resize((size, size), Image.LANCZOS).convert("RGBA")

dens = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
for name, m in dens.items():
    d = os.path.join(OUT, f"mipmap-{name}")
    os.makedirs(d, exist_ok=True)
    legacy(int(48 * m)).save(os.path.join(d, "ic_launcher.png"))
    foreground(int(108 * m)).save(os.path.join(d, "ic_launcher_foreground.png"))

v26 = os.path.join(OUT, "mipmap-anydpi-v26")
os.makedirs(v26, exist_ok=True)
open(os.path.join(v26, "ic_launcher.xml"), "w").write('''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
''')
vals = os.path.join(OUT, "values")
os.makedirs(vals, exist_ok=True)
open(os.path.join(vals, "ic_launcher_background.xml"), "w").write('''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#8B6A3E</color>
</resources>
''')
print("ok")
