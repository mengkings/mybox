#!/usr/bin/env python3
"""Generate mybox launcher/logo PNGs (dark rounded square, red play, mybox)."""
import os
from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BG = (5, 8, 18, 255)
RED = (230, 0, 18, 255)
WHITE = (255, 255, 255, 255)
FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
]


def font(size):
    for path in FONT_CANDIDATES:
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def draw_icon(size, with_text=True, round_mask=False):
    s = size * 4
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    radius = int(s * (0.5 if round_mask else 0.22))
    d.rounded_rectangle([0, 0, s - 1, s - 1], radius=radius, fill=BG)
    # red play triangle, upper center
    cx, cy = s * 0.52, s * 0.36
    w, h = s * 0.30, s * 0.34
    d.polygon([(cx - w / 2, cy - h / 2), (cx - w / 2, cy + h / 2), (cx + w / 2, cy)], fill=RED)
    if with_text:
        f = font(int(s * 0.20))
        d.text((s / 2, s * 0.72), "mybox", font=f, fill=WHITE, anchor="mm")
    return img.resize((size, size), Image.LANCZOS)


def save(img, rel):
    path = os.path.join(ROOT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path)
    print("wrote", rel)


def main():
    save(draw_icon(512), "app/src/main/res/drawable/mybox_logo.png")
    save(draw_icon(432), "app/src/main/res/drawable/mybox_launcher_foreground.png")
    for density, size in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96),
                          ("xxhdpi", 144), ("xxxhdpi", 192)]:
        save(draw_icon(size), f"app/src/main/res/mipmap-{density}/ic_launcher.png")
        save(draw_icon(size, round_mask=True),
             f"app/src/main/res/mipmap-{density}/ic_launcher_round.png")


if __name__ == "__main__":
    main()
