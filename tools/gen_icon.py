# -*- coding: utf-8 -*-
"""生成应用图标（assets/app.ico + assets/app.png）。

设计：深色圆角方块 + 青色循环箭头 + 中央播放三角（自动循环刷本）。
想换图标时，直接把 assets/app.ico 换成自己的（256x256 多尺寸）即可，
不需要跑这个脚本；它只是给当前仓库提供一份可再生的默认图标。

用法：
    python tools/gen_icon.py
"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter, ImageOps

def _repo_root(start):
    """从脚本位置向上找仓库根（含 VERSION 和 bot/），不依赖 tools/ 这一层。"""
    d = os.path.abspath(start)
    while True:
        if os.path.isfile(os.path.join(d, "VERSION")) and os.path.isdir(os.path.join(d, "bot")):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            raise SystemExit("找不到项目根目录（含 VERSION 和 bot/）：从 %s 向上查找失败" % start)
        d = parent


ROOT = _repo_root(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")

S = 1024          # 超采样画布，最后缩到各尺寸，边缘才平滑
BG_TOP = "#1e3350"
BG_BOTTOM = "#0a1018"
TEAL = (47, 211, 192)
TEAL_DARK = (24, 150, 140)
BLUE = (86, 141, 255)
WHITE = (240, 247, 255)


def rounded_gradient(size=S):
    """深色竖向渐变，裁成圆角矩形。"""
    g = Image.linear_gradient("L").resize((size, size))
    g = g.rotate(90, expand=True)          # 让渐变沿垂直方向
    bg = ImageOps.colorize(g, BG_BOTTOM, BG_TOP)
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, size - 1, size - 1), radius=int(size * 0.22), fill=255
    )
    bg.putalpha(mask)
    return bg


def arrow_head(draw, cx, cy, radius, angle_deg, size, color, cw=True):
    """在半径 radius、角度 angle_deg 处画一个沿切线方向的箭头。"""
    a = math.radians(angle_deg)
    # 圆周上的点
    px, py = cx + math.cos(a) * radius, cy + math.sin(a) * radius
    # 顺时针切线方向（屏幕坐标 y 向下）
    tx, ty = -math.sin(a), math.cos(a)
    if not cw:
        tx, ty = -tx, -ty
    # 尖端沿切线前伸，底边沿半径方向张开
    tip = (px + tx * size * 0.62, py + ty * size * 0.62)
    base_c = (px - tx * size * 0.38, py - ty * size * 0.38)
    nx, ny = math.cos(a), math.sin(a)          # 径向
    b1 = (base_c[0] + nx * size * 0.55, base_c[1] + ny * size * 0.55)
    b2 = (base_c[0] - nx * size * 0.55, base_c[1] - ny * size * 0.55)
    draw.polygon([tip, b1, b2], fill=color)


def build():
    cx = cy = S // 2
    ring_r = int(S * 0.335)
    ring_w = int(S * 0.085)

    base = rounded_gradient()

    # --- 外发光：把箭头画在单独图层上模糊，再叠加 ---
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.arc(
        (cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r),
        start=78, end=30, fill=TEAL + (160,), width=ring_w,
    )
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.03))
    base.alpha_composite(glow)

    # --- 主环：留一个缺口给箭头（58° 到 28°，顺时针绕一圈）---
    ring = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ring)
    rd.arc(
        (cx - ring_r, cy - ring_r, cx + ring_r, cy + ring_r),
        start=78, end=30, fill=TEAL, width=ring_w,
    )
    arrow_head(rd, cx, cy, ring_r, 30, S * 0.105, TEAL)
    base.alpha_composite(ring)

    # --- 中央播放三角 ---
    tri = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    td = ImageDraw.Draw(tri)
    half = int(S * 0.115)
    shift = int(S * 0.012)
    td.polygon(
        [(cx - half + shift, cy - half * 1.18),
         (cx - half + shift, cy + half * 1.18),
         (cx + half * 1.15 + shift, cy)],
        fill=WHITE,
    )
    tri = tri.filter(ImageFilter.GaussianBlur(S * 0.004))   # 抹掉硬边
    base.alpha_composite(tri)

    # --- 右下角一点蓝色点缀（小尺寸下几乎看不见，但 32px 以上有层次）---
    dot = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    dd = ImageDraw.Draw(dot)
    dot_r = int(S * 0.028)
    dx = int(cx + ring_r * math.cos(math.radians(-38)))
    dy = int(cy + ring_r * math.sin(math.radians(-38)))
    dd.ellipse((dx - dot_r, dy - dot_r, dx + dot_r, dy + dot_r), fill=BLUE)
    base.alpha_composite(dot)

    os.makedirs(ASSETS, exist_ok=True)
    png = base.resize((512, 512), Image.LANCZOS)
    png.save(os.path.join(ASSETS, "app.png"))

    sizes = [(16, 16), (20, 20), (24, 24), (32, 32), (40, 40),
             (48, 48), (64, 64), (128, 128), (256, 256)]
    base.save(os.path.join(ASSETS, "app.ico"), format="ICO", sizes=sizes)
    print("wrote", os.path.join(ASSETS, "app.ico"))
    print("wrote", os.path.join(ASSETS, "app.png"))


if __name__ == "__main__":
    build()
