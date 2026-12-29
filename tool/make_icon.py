# -*- coding: utf-8 -*-
"""SEEPIANO 图标生成器（Google / Material 风格，纯 Pillow 矢量感绘制）。

用法: python make_icon.py [outdir]
输出 1024 的 PNG 候选（google_a/b/c/d.png）与 contact_sheet.png。
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

S = 4  # supersample
N = 1024

# Google brand palette (Material)
BLUE = (66, 133, 244)      # #4285F4
RED = (234, 67, 53)        # #EA4335
YELLOW = (251, 188, 5)     # #FBBC05
GREEN = (52, 168, 83)      # #34A853
GREY = (32, 33, 36)        # #202124
LIGHT = (248, 249, 250)    # #F8F9FA
WHITE = (255, 255, 255)


def new_canvas(bg, radius=232):
    img = Image.new("RGBA", (N * S, N * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle((0, 0, N * S - 1, N * S - 1), radius=radius * S, fill=bg)
    return img


def rr(d, box, r, fill):
    x0, y0, x1, y1 = [int(v * S) for v in box]
    d.rounded_rectangle((x0, y0, x1, y1), radius=int(r * S), fill=fill)


def shadow_layer(draw_fn, blur=18):
    """draw_fn(draw) on a transparent layer, then blur -> shadow."""
    lay = Image.new("RGBA", (N * S, N * S), (0, 0, 0, 0))
    draw_fn(ImageDraw.Draw(lay))
    return lay.filter(ImageFilter.GaussianBlur(blur * S))


def keyboard(img, x0=112, x1=912, y0=654, y1=902, white=WHITE, divider=None,
             black=GREY, shadow=True):
    """Piano keyboard block: rounded board, 7 white keys, 5 black keys."""
    d = ImageDraw.Draw(img)
    w = x1 - x0
    if shadow:
        img.alpha_composite(shadow_layer(
            lambda dd: dd.rounded_rectangle(
                (int(x0 * S), int((y0 + 16) * S), int(x1 * S), int((y1 + 16) * S)),
                radius=28 * S, fill=(0, 0, 0, 90)), 14))
    rr(d, (x0, y0, x1, y1), 30, white)
    div = divider or BLUE
    # white key separators
    for i in range(1, 7):
        bx = x0 + w * i / 7.0
        bx = int(round(bx))
        rr(d, (bx - 4, y0 + 14, bx + 4, y1 - 14), 4, div)
    # black keys (2-3 grouping): boundaries indexes 1,2,4,5,6
    for bi in (1, 2, 4, 5, 6):
        bx = x0 + w * bi / 7.0
        hw = 31
        rr(d, (bx - hw, y0 + 6, bx + hw, y0 + 6 + (y1 - y0) * 0.60), 20, black)
    return img


def bars(img, colors, centers, tops, width=96, bottom=636):
    d = ImageDraw.Draw(img)
    for c, cx, top in zip(colors, centers, tops):
        rr(d, (cx - width / 2, top, cx + width / 2, bottom), width / 2, c)
    return img


def dot_highlight(img):
    d = ImageDraw.Draw(img)
    for cx, cy, r in [(262, 128, 30), (512, 82, 22), (762, 128, 30)]:
        d.ellipse(((cx - r) * S, (cy - r) * S, (cx + r) * S, (cy + r) * S),
                  fill=(255, 255, 255, 60))
    return img


def finish(img):
    return img.resize((N, N), Image.LANCZOS)


BROWN = (140, 79, 38)  # #8C4F26 用户指定的底色

# 统一深色系（在 #8C4F26 上的低明度配色）
D_BLUE = (38, 74, 116)
D_GREEN = (33, 84, 62)
D_GOLD = (112, 88, 32)
D_RED = (120, 50, 37)
D_BOARD = (50, 31, 18)
D_BLACK = (20, 12, 7)


def variant_a(out):
    """Brown field #8C4F26, all-dark tonal palette (deep blue/gold/green/red bars, dark keyboard)."""
    img = new_canvas(BROWN)
    bars(img, [D_RED, D_GOLD, D_GREEN, D_BLUE], [287, 437, 587, 737],
         [216, 116, 286, 176])
    keyboard(img, white=D_BOARD, divider=BROWN, black=D_BLACK)
    img = finish(img)
    img.save(out)
    return img


def variant_b(out):
    """White field, dark keyboard, Google-color bars + blue key separators."""
    img = new_canvas(WHITE)
    # blue rounded 'screen' behind the waterfall
    d = ImageDraw.Draw(img)
    rr(d, (86, 86, 938, 600), 96, BLUE)
    bars(img, [RED, YELLOW, GREEN, WHITE], [287, 437, 587, 737],
         [210, 140, 292, 180], bottom=600)
    keyboard(img, shadow=True, black=GREY, divider=BLUE)
    img = finish(img)
    img.save(out)
    return img


def variant_c(out):
    """Material You pastel: light-blue field, colorful round bars, paper-white keyboard."""
    img = new_canvas((232, 240, 254))
    bars(img, [RED, YELLOW, GREEN, BLUE], [287, 437, 587, 737],
         [226, 128, 300, 186])
    keyboard(img, white=WHITE, divider=(232, 240, 254), shadow=False)
    img = finish(img)
    img.save(out)
    return img


def variant_d(out):
    """Google pinwheel-meets-keyboard: four arc bars + blue key field."""
    img = new_canvas(WHITE)
    d = ImageDraw.Draw(img)
    # big blue circle badge
    d.ellipse((96 * S, 96 * S, 928 * S, 928 * S), fill=BLUE)
    # 4 white/colored bars inside (waterfall)
    bars(img, [WHITE, YELLOW, RED, GREEN], [364, 464, 564, 664],
         [250, 196, 330, 240], width=72, bottom=620)
    # keyboard moved up on the badge, white keys
    keyboard(img, x0=190, x1=834, y0=640, y1=830, white=WHITE,
             divider=BLUE, black=GREY, shadow=False)
    img = finish(img)
    img.save(out)
    return img


def main():
    outdir = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(outdir, exist_ok=True)
    voters = [
        ("google_a", variant_a),
        ("google_b", variant_b),
        ("google_c", variant_c),
        ("google_d", variant_d),
    ]
    imgs = []
    for name, fn in voters:
        im = fn(os.path.join(outdir, name + ".png"))
        imgs.append((name, im))
        print("wrote", name)
    # contact sheet 2x2 with dark+light background preview
    sheet = Image.new("RGB", (1240, 1240), (240, 244, 248))
    for i, (name, im) in enumerate(imgs):
        x = 30 + (i % 2) * 600
        y = 30 + (i // 2) * 600
        thumb = im.resize((560, 560), Image.LANCZOS)
        sheet.paste(thumb, (x + 20, y + 20), thumb)
    sheet.save(os.path.join(outdir, "contact_sheet.png"))
    print("wrote contact_sheet.png")


if __name__ == "__main__":
    main()
