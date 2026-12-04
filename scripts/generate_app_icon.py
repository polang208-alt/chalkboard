#!/usr/bin/env python3
"""生成「粉笔黑板」应用图标（母版 1024×1024），再从母版导出各平台尺寸。

设计：深墨绿黑板底 + 细微粉笔灰颗粒 + 一支奶油色粉笔，正拖出一笔手写
尾迹；尾迹末端用暖黄点缀。纯程序绘制，无外部素材，便于复现与迭代。

用法：
    python3 scripts/generate_app_icon.py            # 生成母版 + 导出全部尺寸
    python3 scripts/generate_app_icon.py --draft    # 只出 /tmp 母版草图，便于预览
"""
from __future__ import annotations

import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIZE = 1024

BG_TOP = (34, 48, 40)       # #223028
BG_BOTTOM = (17, 24, 20)    # #111814
CHALK = (244, 239, 224)     # #F4EFE0 奶油白粉笔
CHALK_WARM = (235, 214, 90)  # #EBD65A 暖黄


def _smooth_noise(size: int, cell: int, rng: np.random.Generator) -> np.ndarray:
    small = rng.random((cell, cell))
    img = Image.fromarray((small * 255).astype(np.uint8), "L").resize(
        (size, size), Image.BICUBIC
    )
    return np.asarray(img, dtype=np.float32) / 255.0


def _background(rng: np.random.Generator) -> Image.Image:
    yy = np.linspace(0.0, 1.0, SIZE, dtype=np.float32)[:, None]
    top = np.array(BG_TOP, dtype=np.float32)
    bot = np.array(BG_BOTTOM, dtype=np.float32)
    base = top[None, None, :] * (1 - yy[:, :, None]) + bot[None, None, :] * yy[:, :, None]
    base = np.repeat(base, SIZE, axis=1)
    grain = (rng.standard_normal((SIZE, SIZE, 1)) * 2.6).astype(np.float32)
    base = np.clip(base + grain, 0, 255)
    cx = np.linspace(-1, 1, SIZE, dtype=np.float32)
    r = np.sqrt(cx[None, :] ** 2 + cx[:, None] ** 2)
    vig = np.clip(1.0 - 0.32 * np.clip(r - 0.30, 0, None) ** 1.4, 0.0, 1.0)
    base = base * vig[:, :, None]
    return Image.fromarray(base.astype(np.uint8), "RGB")


def _bezier(p0, p1, p2, p3, n=400):
    t = np.linspace(0, 1, n, dtype=np.float32)[:, None]
    mt = 1 - t
    return (mt ** 3 * np.array(p0) + 3 * mt ** 2 * t * np.array(p1)
            + 3 * mt * t ** 2 * np.array(p2) + t ** 3 * np.array(p3))


def _rough_up(mask: np.ndarray, rng: np.random.Generator,
              grain: float = 0.30) -> np.ndarray:
    low = _smooth_noise(SIZE, 40, rng)
    mask = mask * (1.0 - grain + grain * low)
    speck = rng.random((SIZE, SIZE)).astype(np.float32)
    mask = mask * np.where(speck < 0.035, 0.58, 1.0)
    mask = np.clip(mask, 0.0, 1.0)
    return np.asarray(
        Image.fromarray((mask * 255).astype(np.uint8), "L").filter(
            ImageFilter.GaussianBlur(0.9)
        ), dtype=np.float32) / 255.0


def _mask_from_draw(fn) -> np.ndarray:
    layer = Image.new("L", (SIZE, SIZE), 0)
    fn(ImageDraw.Draw(layer))
    return np.asarray(layer, dtype=np.float32) / 255.0


def _shadow(img: Image.Image, mask: np.ndarray, dx: int, dy: int, blur: int,
            alpha: float) -> None:
    sh = Image.fromarray((np.clip(mask * alpha, 0, 1) * 255).astype(np.uint8), "L")
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    sh = sh.transform((SIZE, SIZE), Image.AFFINE, (1, 0, -dx, 0, 1, -dy),
                      resample=Image.BICUBIC)
    img.paste(Image.new("RGB", (SIZE, SIZE), (0, 0, 0)), (0, 0), sh)


def _paste(img: Image.Image, mask: np.ndarray, color) -> None:
    a = Image.fromarray((np.clip(mask, 0, 1) * 255).astype(np.uint8), "L")
    img.paste(Image.new("RGB", (SIZE, SIZE), color), (0, 0), a)


def _chalk_stick(tip, back, width: float, rng: np.random.Generator):
    """返回 (覆盖蒙版, 明暗着色图)：笔尖圆头、笔尾平头，模拟一支粉笔。"""
    tx, ty = tip
    bx, by = back
    dx, dy = bx - tx, by - ty
    length = math.hypot(dx, dy)
    ux, uy = dx / length, dy / length
    # 垂直方向单位向量
    px, py = -uy, ux
    hw = width / 2

    # 蒙版：平尾多边 + 笔尖圆头
    def draw(d: ImageDraw.ImageDraw):
        d.polygon([
            (bx + px * hw, by + py * hw),
            (bx - px * hw, by - py * hw),
            (tx - px * hw, ty - py * hw),
            (tx + px * hw, ty + py * hw),
        ], fill=255)
        d.ellipse([tx - hw, ty - hw, tx + hw, ty + hw], fill=255)

    mask = _mask_from_draw(draw)

    # 圆柱明暗：距轴心越近越亮
    yy, xx = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
    relx = xx - tx
    rely = yy - ty
    along = relx * ux + rely * uy
    perp = relx * px + rely * py
    t = np.clip(np.abs(perp) / (width / 2), 0, 1)
    shade = (1.0 - 0.42 * t ** 1.7).astype(np.float32)  # 中间亮、边缘暗
    # 轴向两端略暗，增加体积
    tt = np.clip(along / length, 0, 1)
    shade *= (0.86 + 0.14 * np.sin(np.clip(tt, 0, 1) * math.pi)) ** 0.5

    tex = 0.90 + 0.10 * _smooth_noise(SIZE, 60, rng)
    grain = rng.standard_normal((SIZE, SIZE)).astype(np.float32)
    shade = np.clip(shade * tex * (1.0 + grain * 0.015), 0, 1)

    base = np.array(CHALK, dtype=np.float32)[None, None, :] / 255.0
    rgb = (base * shade[:, :, None] * 255).clip(0, 255).astype(np.uint8)
    return mask, Image.fromarray(rgb, "RGB")


def build_master(draft: bool = False) -> Image.Image:
    rng = np.random.default_rng(20261128)
    img = _background(rng)

    # 粉笔：笔尖在右下，笔身斜向左上
    tip = (646, 724)
    r = math.radians(212)  # 由笔尖指向笔尾（左上）
    back = (tip[0] + math.cos(r) * 605, tip[1] + math.sin(r) * 605)
    stick_mask, stick_rgb = _chalk_stick(tip, back, 112, rng)

    # 尾迹：笔尖拖出的一笔奶油色手写弧线，末端收锋
    trail = _bezier((652, 736), (772, 842), (930, 800), (944, 654), n=300)
    def draw_trail(d: ImageDraw.ImageDraw):
        n = len(trail)
        for i in range(n - 1):
            u = i / (n - 1)
            w = 62 * (1 - u) ** 0.72 + 9
            d.line([tuple(trail[i]), tuple(trail[i + 1])], fill=255,
                   width=int(max(8, w)))
    trail_mask = _mask_from_draw(draw_trail)
    trail_mask = _rough_up(trail_mask, rng, grain=0.15)

    # 末端一小截暖黄 + 收笔重点
    end = _bezier((884, 776), (930, 730), (940, 700), (944, 652), n=90)
    def draw_end(d: ImageDraw.ImageDraw):
        n = len(end)
        for i in range(n - 1):
            u = i / (n - 1)
            w = 17 * (1 - u) + 9
            d.line([tuple(end[i]), tuple(end[i + 1])], fill=255, width=int(w))
        d.ellipse([944 - 7, 652 - 7, 944 + 7, 652 + 7], fill=255)
    end_mask = _mask_from_draw(draw_end)
    end_mask = _rough_up(end_mask, rng, grain=0.18)

    # 阴影 → 尾迹（奶油）→ 末端（暖黄）→ 粉笔
    _shadow(img, np.maximum(stick_mask, trail_mask), 12, 18, 24, 0.36)
    _paste(img, trail_mask * 0.97, CHALK)
    _paste(img, end_mask, CHALK_WARM)
    a = Image.fromarray((np.clip(stick_mask, 0, 1) * 255).astype(np.uint8), "L")
    img.paste(stick_rgb, (0, 0), a)

    # 零散粉笔灰
    dust = Image.new("L", (SIZE, SIZE), 0)
    dd = ImageDraw.Draw(dust)
    for _ in range(90):
        x = rng.uniform(120, 900)
        y = rng.uniform(120, 900)
        rr = rng.uniform(0.7, 2.4)
        dd.ellipse([x - rr, y - rr, x + rr, y + rr],
                   fill=int(rng.uniform(25, 90)))
    dust = dust.filter(ImageFilter.GaussianBlur(0.6))
    img.paste(Image.new("RGB", (SIZE, SIZE), CHALK), (0, 0), dust)

    return img


IOS_ICONS = {
    "Icon-App-20x20@1x.png": 20, "Icon-App-20x20@2x.png": 40,
    "Icon-App-20x20@3x.png": 60, "Icon-App-29x29@1x.png": 29,
    "Icon-App-29x29@2x.png": 58, "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40, "Icon-App-40x40@2x.png": 80,
    "Icon-App-40x40@3x.png": 120, "Icon-App-60x60@2x.png": 120,
    "Icon-App-60x60@3x.png": 180, "Icon-App-76x76@1x.png": 76,
    "Icon-App-76x76@2x.png": 152, "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024x1024@1x.png": 1024,
}

WEB_ICONS = {
    "Icon-192.png": (192, 1.0), "Icon-512.png": (512, 1.0),
    "Icon-maskable-192.png": (192, 0.78), "Icon-maskable-512.png": (512, 0.78),
}


def _resized(master: Image.Image, px: int, content_scale: float = 1.0) -> Image.Image:
    if content_scale == 1.0:
        return master.resize((px, px), Image.LANCZOS)
    inner = int(round(px * content_scale))
    canvas = Image.new("RGB", (px, px), BG_BOTTOM)
    canvas.paste(master.resize((inner, inner), Image.LANCZOS),
                 ((px - inner) // 2, (px - inner) // 2))
    return canvas


def export_all(master: Image.Image) -> None:
    ios_dir = os.path.join(ROOT, "ios", "Runner", "Assets.xcassets",
                           "AppIcon.appiconset")
    for name, px in IOS_ICONS.items():
        master.resize((px, px), Image.LANCZOS).save(
            os.path.join(ios_dir, name), "PNG")
    web_dir = os.path.join(ROOT, "web", "icons")
    for name, (px, scale) in WEB_ICONS.items():
        _resized(master, px, scale).save(os.path.join(web_dir, name), "PNG")
    _resized(master, 32, 1.0).save(os.path.join(ROOT, "web", "favicon.png"), "PNG")


def main() -> None:
    master = build_master("--draft" in sys.argv)
    if "--draft" in sys.argv:
        out = "/tmp/chalkboard_icon_draft.png"
        master.save(out, "PNG")
        print(out)
        return
    export_all(master)
    print("icons exported")


if __name__ == "__main__":
    main()
