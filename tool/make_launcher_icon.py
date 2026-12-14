"""Grand Library 런처 아이콘 생성기 (재현 가능).

사용: python3 tool/make_launcher_icon.py            → branding/ 아래 모든 크기 생성
필요: pip install cairocffi pillow

디자인
- 배경: 딥 네이비 #162136 (위가 살짝 밝은 은은한 상하 그라데이션)
- 메인: 위를 감싸는 고전 도서관 아치 창(웜 골드 #E2B45A 굵은 선 + 안쪽 가는 선 + 쐐기돌)
- 중앙: 굵고 또렷한 펼쳐진 책 (아이보리 #F6F1E7 페이지 + 웜 골드 테두리)
- 포인트: 책 위로 길게 내려오는 웜 골드 책갈피 리본 (끝은 V자 홈)
작은 홈 화면 크기(48px)에서도 뭉개지지 않게 선은 굵게, 색 대비는 크게.
"""
import math
import os
import sys

import cairocffi as cairo
from PIL import Image

NAVY = (0x16, 0x21, 0x36)
NAVY_TOP = (0x1E, 0x2C, 0x47)
NAVY_BOTTOM = (0x11, 0x1A, 0x2B)
GOLD = (0xE2, 0xB4, 0x5A)
GOLD_DARK = (0xB8, 0x89, 0x38)
IVORY = (0xF6, 0xF1, 0xE7)
IVORY_SHADE = (0xE4, 0xDA, 0xC6)
WINDOW = (0x22, 0x33, 0x52)

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "branding")


def rgb(c, a=1.0):
    return (c[0] / 255, c[1] / 255, c[2] / 255, a)


def background(ctx, size):
    g = cairo.LinearGradient(0, 0, 0, size)
    g.add_color_stop_rgb(0, *rgb(NAVY_TOP)[:3])
    g.add_color_stop_rgb(0.55, *rgb(NAVY)[:3])
    g.add_color_stop_rgb(1, *rgb(NAVY_BOTTOM)[:3])
    ctx.set_source(g)
    ctx.paint()


def symbol(ctx, x0, y0, s, mono=False):
    """심볼을 (x0, y0)에서 한 변 s인 정사각형 안에 그려요. mono면 흰색 한 가지(테마 아이콘).

    구도: 책보다 넓은 고전 아치 문(기둥머리 · 문턱 · 쐐기돌)이 위를 감싸고,
    그 안 가운데에 펼쳐진 책, 책등에서 문턱 아래까지 금빛 리본이 길게 내려와요.
    (아치가 책보다 넓어서 자물쇠처럼 보이지 않아요)
    """

    def P(x, y):
        return x0 + x * s, y0 + y * s

    def col(c, a=1.0):
        return (1, 1, 1, a) if mono else rgb(c, a)

    ctx.set_line_join(cairo.LINE_JOIN_ROUND)
    ctx.set_line_cap(cairo.LINE_CAP_ROUND)

    # ---- 아치 문 ----
    cx, left, right, top, sill = 0.5, 0.11, 0.89, 0.05, 0.86
    r = (right - left) / 2
    spring = top + r  # 아치가 시작되는 높이 (기둥머리)

    def arch(inset):
        l, rr = left + inset, right - inset
        rad = (rr - l) / 2
        ctx.new_path()
        ctx.move_to(*P(l, sill))
        ctx.line_to(*P(l, spring))
        ctx.arc(*P(cx, spring), rad * s, math.pi, 2 * math.pi)
        ctx.line_to(*P(rr, sill))

    if not mono:
        arch(0)
        ctx.close_path()
        g = cairo.LinearGradient(0, y0 + top * s, 0, y0 + sill * s)
        g.add_color_stop_rgba(0, *rgb(WINDOW, 1.0))
        g.add_color_stop_rgba(1, *rgb(WINDOW, 0.15))
        ctx.set_source(g)
        ctx.fill()
    arch(0)
    ctx.set_source_rgba(*col(GOLD))
    ctx.set_line_width(0.062 * s)
    ctx.stroke()
    arch(0.075)
    ctx.set_source_rgba(*col(GOLD, 0.5 if not mono else 1.0))
    ctx.set_line_width(0.022 * s)
    ctx.stroke()
    # 기둥머리 (아치가 시작되는 곳의 가로 장식)
    for x in (left, right):
        ctx.new_path()
        ctx.rectangle(*P(x - 0.06, spring - 0.012), 0.12 * s, 0.044 * s)
        ctx.set_source_rgba(*col(GOLD))
        ctx.fill()
    # 문턱
    ctx.new_path()
    ctx.rectangle(*P(left - 0.065, sill - 0.006), (right - left + 0.13) * s, 0.05 * s)
    ctx.set_source_rgba(*col(GOLD))
    ctx.fill()
    # 쐐기돌
    kw, kh = 0.09, 0.08
    ky = top - 0.018
    ctx.new_path()
    ctx.move_to(*P(cx - kw / 2, ky))
    ctx.line_to(*P(cx + kw / 2, ky))
    ctx.line_to(*P(cx + kw / 2 * 0.6, ky + kh))
    ctx.line_to(*P(cx - kw / 2 * 0.6, ky + kh))
    ctx.close_path()
    ctx.fill()

    # ---- 펼쳐진 책 (아치 안 가운데, 굵고 또렷하게) ----
    spine_top, spine_bot = 0.475, 0.735
    outer_top, outer_bot = 0.43, 0.695
    lx, rx = 0.205, 0.795

    def page(side):
        o = lx if side < 0 else rx
        ctx.new_path()
        ctx.move_to(*P(0.5, spine_top))
        ctx.curve_to(*P(0.5 + side * 0.10, spine_top - 0.06),
                     *P(0.5 + side * 0.22, outer_top - 0.03),
                     *P(o, outer_top))
        ctx.line_to(*P(o, outer_bot))
        ctx.curve_to(*P(0.5 + side * 0.22, outer_bot - 0.035),
                     *P(0.5 + side * 0.10, spine_bot - 0.05),
                     *P(0.5, spine_bot))
        ctx.close_path()

    # 표지(뒤 판, 금색): 페이지보다 아래로 두툼하게
    ctx.save()
    ctx.translate(0, 0.032 * s)
    for side in (-1, 1):
        page(side)
        ctx.set_source_rgba(*col(GOLD))
        ctx.fill_preserve()
        ctx.set_line_width(0.05 * s)
        ctx.stroke()
    ctx.restore()
    for side in (-1, 1):
        page(side)
        if mono:
            # 테마 아이콘: 페이지는 비우고 테두리만 (아치와 구분되게)
            ctx.save()
            ctx.set_operator(cairo.OPERATOR_CLEAR)
            ctx.fill_preserve()
            ctx.restore()
            ctx.set_source_rgba(1, 1, 1, 1)
            ctx.set_line_width(0.034 * s)
            ctx.stroke()
            continue
        g = cairo.LinearGradient(x0 + 0.5 * s, 0, x0 + (0.5 + side * 0.3) * s, 0)
        g.add_color_stop_rgba(0, *rgb(IVORY_SHADE))
        g.add_color_stop_rgba(0.3, *rgb(IVORY))
        g.add_color_stop_rgba(1, *rgb(IVORY))
        ctx.set_source(g)
        ctx.fill_preserve()
        ctx.set_source_rgba(*rgb(GOLD))
        ctx.set_line_width(0.024 * s)
        ctx.stroke()
    if not mono:
        ctx.set_source_rgba(*rgb(GOLD_DARK, 0.38))
        ctx.set_line_width(0.012 * s)
        for side in (-1, 1):
            for k in range(3):
                yy = 0.515 + k * 0.05
                ctx.move_to(*P(0.5 + side * 0.075, yy + 0.01))
                ctx.curve_to(*P(0.5 + side * 0.14, yy - 0.01),
                             *P(0.5 + side * 0.2, yy - 0.01),
                             *P(0.5 + side * 0.25, yy - 0.004))
                ctx.stroke()
        ctx.set_source_rgba(*rgb(GOLD_DARK, 0.9))
        ctx.set_line_width(0.016 * s)
        ctx.move_to(*P(0.5, spine_top + 0.01))
        ctx.line_to(*P(0.5, spine_bot - 0.01))
        ctx.stroke()

    # ---- 책갈피 리본: 책등 옆에서 문턱 아래까지 길게 ----
    rw = 0.082
    rl, rr_ = 0.528, 0.528 + rw
    rtop, rbot, notch = 0.40, 0.985, 0.055
    ctx.new_path()
    ctx.move_to(*P(rl, rtop))
    ctx.line_to(*P(rr_, rtop))
    ctx.line_to(*P(rr_, rbot))
    ctx.line_to(*P((rl + rr_) / 2, rbot - notch))
    ctx.line_to(*P(rl, rbot))
    ctx.close_path()
    if mono:
        ctx.save()
        ctx.set_operator(cairo.OPERATOR_CLEAR)
        ctx.set_line_width(0.045 * s)
        ctx.stroke_preserve()
        ctx.restore()
        ctx.set_source_rgba(1, 1, 1, 1)
        ctx.fill()
        return
    ctx.save()
    ctx.translate(0.012 * s, 0.01 * s)
    ctx.set_source_rgba(0, 0, 0, 0.25)
    ctx.fill_preserve()
    ctx.restore()
    ctx.set_source_rgba(*rgb(GOLD))
    ctx.fill_preserve()
    ctx.set_source_rgba(*rgb(GOLD_DARK))
    ctx.set_line_width(0.014 * s)
    ctx.stroke()
    ctx.set_source_rgba(1, 1, 1, 0.24)
    ctx.set_line_width(0.016 * s)
    ctx.move_to(*P((rl + rr_) / 2 - 0.012, rtop + 0.02))
    ctx.line_to(*P((rl + rr_) / 2 - 0.012, rbot - notch - 0.03))
    ctx.stroke()


def render(size, kind):
    """kind: legacy(둥근 사각) · round(원) · fg(적응형 앞) · bg(적응형 뒤) · mono(테마) · store(512 정사각)"""
    S = 1024
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, S, S)
    ctx = cairo.Context(surf)
    if kind in ("legacy", "round", "store"):
        ctx.save()
        if kind == "legacy":
            r = S * 0.2
            ctx.new_path()
            ctx.arc(S - r, r, r, -math.pi / 2, 0)
            ctx.arc(S - r, S - r, r, 0, math.pi / 2)
            ctx.arc(r, S - r, r, math.pi / 2, math.pi)
            ctx.arc(r, r, r, math.pi, 1.5 * math.pi)
            ctx.close_path()
            ctx.clip()
        elif kind == "round":
            ctx.arc(S / 2, S / 2, S / 2, 0, 2 * math.pi)
            ctx.clip()
        background(ctx, S)
        ctx.restore()
        box = S * (0.78 if kind != "round" else 0.70)
        symbol(ctx, (S - box) / 2, (S - box) / 2 - box * 0.015, box)
    elif kind == "bg":
        background(ctx, S)
    elif kind in ("fg", "mono"):
        # 적응형: 108dp 캔버스. 심볼 가장 먼 점(문턱 모서리 · 리본 끝)이
        # 안전 원(지름 66dp) 안에 들어오게 ≈ 0.505 (생성 뒤 자동 검사)
        box = S * 0.505
        symbol(ctx, (S - box) / 2, (S - box) / 2 - box * 0.015, box, mono=(kind == "mono"))
    buf = surf.get_data()
    img = Image.frombuffer("RGBA", (S, S), bytes(buf), "raw", "BGRA", 0, 1)
    # cairo는 미리 곱한 알파 → 보통 알파로
    img = Image.fromarray(__import__("numpy").array(img)) if False else img
    img = unpremultiply(img)
    return img.resize((size, size), Image.LANCZOS)


def unpremultiply(img):
    import numpy as np
    a = np.asarray(img).astype("float32")
    alpha = a[..., 3:4] / 255.0
    rgbv = np.where(alpha > 0, a[..., :3] / np.maximum(alpha, 1e-6), 0)
    out = np.concatenate([np.clip(rgbv, 0, 255), a[..., 3:4]], axis=-1).astype("uint8")
    return Image.fromarray(out, "RGBA")


DENSITIES = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}

ADAPTIVE_XML = """<?xml version="1.0" encoding="utf-8"?>
<!-- Grand Library 적응형 아이콘 (tool/make_launcher_icon.py로 생성) -->
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@mipmap/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
"""


def check_safe_zone(path):
    """적응형 앞 레이어가 안전 원(108dp 중 지름 66dp) 밖으로 나가지 않는지 검사"""
    img = Image.open(path)
    size = img.size[0]
    c, r = size / 2, size * 33 / 108
    a = img.split()[3].load()
    far = max((math.hypot(x + .5 - c, y + .5 - c)
               for y in range(size) for x in range(size) if a[x, y] > 8), default=0)
    if far > r:
        raise SystemExit(f"안전 영역을 벗어났어요: {far:.1f} > {r:.1f}")
    print(f"safe zone ok: {far:.1f} <= {r:.1f}")


def main():
    res = os.path.join(ROOT, "android", "res")
    for d, k in DENSITIES.items():
        out = os.path.join(res, f"mipmap-{d}")
        os.makedirs(out, exist_ok=True)
        legacy = round(48 * k)
        layer = round(108 * k)
        render(legacy, "legacy").save(os.path.join(out, "ic_launcher.png"))
        render(legacy, "round").save(os.path.join(out, "ic_launcher_round.png"))
        render(layer, "fg").save(os.path.join(out, "ic_launcher_foreground.png"))
        render(layer, "bg").convert("RGB").save(os.path.join(out, "ic_launcher_background.png"))
        render(layer, "mono").save(os.path.join(out, "ic_launcher_monochrome.png"))
    anydpi = os.path.join(res, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    for name in ("ic_launcher.xml", "ic_launcher_round.xml"):
        with open(os.path.join(anydpi, name), "w", encoding="utf-8") as f:
            f.write(ADAPTIVE_XML)
    render(512, "store").convert("RGB").save(os.path.join(ROOT, "icon-512.png"))
    check_safe_zone(os.path.join(res, "mipmap-xxxhdpi", "ic_launcher_foreground.png"))
    render(1024, "fg").save(os.path.join(ROOT, "icon-foreground-1024.png"))
    print("ok:", os.path.relpath(res))


if __name__ == "__main__":
    sys.exit(main())
