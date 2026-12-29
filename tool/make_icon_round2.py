# -*- coding: utf-8 -*-
"""第 2 轮图标候选：底色 #8C4F26，统一深色系；替换"天线+路由器"构图。
候选 e：连音符 ♫（beamed eighth notes）
候选 g：钢琴卷帘瀑布（水平音符块梯级下落）+ 键盘
"""
import math
import os
import sys

from PIL import Image, ImageDraw

from make_icon import (S, N, new_canvas, rr, keyboard, finish, BROWN,
                       D_BLUE, D_GREEN, D_GOLD, D_RED, D_BOARD, D_BLACK)


def draw_rot(img, cx, cy, w, h, fn, angle=0.0):
    """在 (cx,cy) 处画旋转后的图形。fn(draw, ox, oy) 以原点中心绘制（内部单位是已乘 S 的像素）。"""
    pad = int(max(w, h) * 1.6) + 8
    lay = Image.new("RGBA", (pad * S, pad * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(lay)
    fn(d, pad * S / 2, pad * S / 2)
    if angle:
        lay = lay.rotate(angle, resample=Image.BICUBIC)
    img.alpha_composite(lay, (int(cx * S - pad * S / 2), int(cy * S - pad * S / 2)))


def variant_e(out):
    """Beamed eighth notes (♫) in dark navy on #8C4F26."""
    img = new_canvas(BROWN)
    c = D_BLUE
    # note heads (tilted ellipses)
    for hx, hy in [(332, 706), (672, 632)]:
        def eh(d, ox, oy):
            d.ellipse((ox - 112 * S, oy - 80 * S, ox + 112 * S, oy + 80 * S), fill=c)
        draw_rot(img, hx, hy, 250, 190, eh, angle=20)
    d = ImageDraw.Draw(img)
    # stems
    rr(d, (436, 240, 486, 712), 25, c)
    rr(d, (776, 168, 826, 638), 25, c)
    # beam: rotated rounded rect rising to the right
    def bm(dd, ox, oy):
        dd.rounded_rectangle((ox - 195 * S, oy - 36 * S, ox + 195 * S, oy + 36 * S),
                             radius=30 * S, fill=c)
    draw_rot(img, 631, 203, 430, 110, bm, angle=14)
    img = finish(img)
    img.save(out)
    return img


def variant_g(out):
    """Piano-roll waterfall: horizontal rounded note pills cascading to a keyboard."""
    img = new_canvas(BROWN)
    d = ImageDraw.Draw(img)
    pills = [
        (150, 140, 610, 236, D_GOLD),      # row 1
        (430, 286, 880, 382, D_GREEN),     # row 2
        (160, 432, 540, 528, D_BLUE),      # row 3
        (560, 578, 870, 674, D_RED),       # row 4
        (300, 724, 700, 820, D_GOLD),      # row 5, shortest fall -> hits keyboard
    ]
    for x0, y0, x1, y1, col in pills:
        rr(d, (x0, y0, x1, y1), (y1 - y0) / 2, col)
    # keyboard strip
    keyboard(img, x0=120, x1=904, y0=838, y1=920, white=D_BOARD,
             divider=BROWN, black=D_BLACK, shadow=False)
    img = finish(img)
    img.save(out)
    return img


def variant_h(out):
    """Single big note head + stem (♪) in dark navy with dark-gold flag."""
    img = new_canvas(BROWN)
    c = D_BLUE
    gold = D_GOLD

    def eh(d, ox, oy):
        d.ellipse((ox - 132 * S, oy - 94 * S, ox + 132 * S, oy + 94 * S), fill=c)
    draw_rot(img, 404, 742, 290, 220, eh, angle=20)
    d = ImageDraw.Draw(img)
    rr(d, (510, 210, 562, 748), 26, c)
    # flag: tapered curved shape built from overlapping rotated rounded rects
    def fl1(dd, ox, oy):
        dd.rounded_rectangle((ox - 110 * S, oy - 30 * S, ox + 110 * S, oy + 30 * S),
                             radius=30 * S, fill=gold)

    draw_rot(img, 640, 262, 250, 90, fl1, angle=-32)
    def fl2(dd, ox, oy):
        dd.rounded_rectangle((ox - 90 * S, oy - 26 * S, ox + 90 * S, oy + 26 * S),
                             radius=26 * S, fill=gold)

    draw_rot(img, 690, 400, 210, 80, fl2, angle=-62)
    img = finish(img)
    img.save(out)
    return img


def main():
    outdir = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(outdir, exist_ok=True)
    items = [("google_e", variant_e), ("google_g", variant_g), ("google_h", variant_h)]
    imgs = []
    for name, fn in items:
        im = fn(os.path.join(outdir, name + ".png"))
        imgs.append(im)
        print("wrote", name)
    sheet = Image.new("RGB", (1860, 1240), (240, 244, 248))
    for i, im in enumerate(imgs):
        thumb = im.resize((560, 560), Image.LANCZOS)
        sheet.paste(thumb, (30 + i * 600, 30), thumb)
    sheet.save(os.path.join(outdir, "round2_sheet.png"))
    print("wrote round2_sheet.png")


if __name__ == "__main__":
    main()
