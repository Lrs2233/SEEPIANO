# -*- coding: utf-8 -*-
"""第 3 轮：回到"竖条音符 + 键盘"构图（用户说之前那个更好），
把配色换成 Material 3 的 tonal 调色板（低饱和，不再鲜艳）。
"""
import os
import sys

from PIL import Image

from make_icon import S, N, new_canvas, rr, bars, keyboard, finish, WHITE, GREY

# ---- Material 3 baseline light scheme tokens ----
M3_PRIMARY = (103, 80, 164)        # #6750A4
M3_ON_PRIMARY = (255, 255, 255)
M3_PRIMARY_CONTAINER = (234, 221, 255)   # #EADDFF
M3_ON_PRIMARY_CONTAINER = (33, 0, 93)    # #21005D
M3_SECONDARY = (98, 91, 113)       # #625B71
M3_SECONDARY_CONTAINER = (232, 222, 248)  # #E8DEF8
M3_TERTIARY = (125, 82, 96)        # #7D5260
M3_TERTIARY_CONTAINER = (255, 216, 228)   # #FFD8E4
M3_ERROR = (179, 38, 30)           # #B3261E
M3_ERROR_CONTAINER = (249, 222, 220)      # #F9DEDC
M3_SURFACE = (254, 247, 255)       # #FEF7FF
M3_SURFACE_VARIANT = (231, 224, 236)      # #E7E0EC
M3_ON_SURFACE = (29, 27, 32)       # #1D1B20
M3_ON_SURFACE_VARIANT = (73, 69, 79)      # #49454F

TOPS = [216, 116, 286, 176]
XS = [287, 437, 587, 737]


def variant_m1(out):
    """M3 primary (deep purple) field + pastel containers; white surface keyboard."""
    img = new_canvas(M3_PRIMARY)
    bars(img, [M3_PRIMARY_CONTAINER, M3_SECONDARY_CONTAINER,
               M3_TERTIARY_CONTAINER, M3_ERROR_CONTAINER], XS, TOPS)
    keyboard(img, white=M3_SURFACE, divider=M3_PRIMARY, black=M3_ON_SURFACE)
    img = finish(img)
    img.save(out)
    return img


def variant_m2(out):
    """M3 primaryContainer (pastel lavender) field + dark tonal bars (primary/tertiary/secondary/error)."""
    img = new_canvas(M3_PRIMARY_CONTAINER)
    bars(img, [M3_PRIMARY, M3_TERTIARY, M3_SECONDARY, M3_ERROR], XS, TOPS)
    keyboard(img, white=M3_SURFACE, divider=M3_PRIMARY, black=M3_ON_SURFACE)
    img = finish(img)
    img.save(out)
    return img


def variant_m3(out):
    """M3 surface field; muted tonal bars drawn from the purple scheme; soft lavender keyboard."""
    img = new_canvas(M3_SURFACE)
    bars(img, [M3_PRIMARY, M3_TERTIARY, M3_SECONDARY, M3_ON_SURFACE_VARIANT], XS, TOPS)
    keyboard(img, white=M3_PRIMARY_CONTAINER, divider=M3_PRIMARY, black=M3_ON_PRIMARY_CONTAINER)
    img = finish(img)
    img.save(out)
    return img


def main():
    outdir = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(outdir, exist_ok=True)
    items = [("google_m1", variant_m1), ("google_m2", variant_m2), ("google_m3", variant_m3)]
    imgs = []
    for name, fn in items:
        im = fn(os.path.join(outdir, name + ".png"))
        imgs.append(im)
        print("wrote", name)
    sheet = Image.new("RGB", (1860, 620), (240, 244, 248))
    for i, im in enumerate(imgs):
        thumb = im.resize((560, 560), Image.LANCZOS)
        sheet.paste(thumb, (30 + i * 600, 30), thumb)
    sheet.save(os.path.join(outdir, "round3_sheet.png"))
    print("wrote round3_sheet.png")


if __name__ == "__main__":
    main()
