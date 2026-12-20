#!/usr/bin/env python3
# design/app-icon/ の SVG から、アプリアイコンの PNG(1024x1024)を書き出す。
#
#   pip install cairosvg pillow
#   python3 scripts/export-app-icon.py
#
# 通常のアイコンは App Store の決まりで透過なしにする(角丸は iOS が付けるので、角丸なしの正方形のまま)。
# ティンテッド用は、iOS が色を付けるので透過ありの白黒のままにする。
# SVG の N は文字ではなく図形にしてあるので、手元のフォントに関係なく同じ形になる。
import io
import pathlib

import cairosvg
from PIL import Image

root = pathlib.Path(__file__).resolve().parent.parent
src = root / "design" / "app-icon"
dst = root / "NotionCard" / "Assets.xcassets" / "AppIcon.appiconset"

for name, opaque in [("AppIcon", True), ("AppIcon-Dark", True), ("AppIcon-Tinted", False)]:
    png = cairosvg.svg2png(url=str(src / f"{name}.svg"), output_width=1024, output_height=1024)
    image = Image.open(io.BytesIO(png))
    image = image.convert("RGB") if opaque else image.convert("RGBA")
    image.save(dst / f"{name}.png", optimize=True)
    print(f"{name}.png", image.size, image.mode)
