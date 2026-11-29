#!/usr/bin/env python3
"""生成 Deeplink 的内置宠物素材。

输出到 ``assets/pets/<id>/``：一个 pack.json 加六张 PNG 帧表（idle / thinking /
attention / error / happy / sleeping）。pack.json 的格式与 dsh-Go 的宠物包
（schema 1）一致，所以这里生成的宠物和从那边导入的宠物走同一条渲染路径。

用法（在本目录的上级，即 projects/deeplink 下）：

    python tool/make_pets.py

改画法就改这个文件，然后重跑；不要手改 PNG。
"""

from __future__ import annotations

import json
import math
import os

from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_ROOT = os.path.normpath(os.path.join(HERE, "..", "assets", "pets"))

# 每只宠物固定的帧数与每帧时长（毫秒）。
ANIMATIONS = {
    "idle": (8, 110, True),
    "thinking": (8, 110, True),
    "attention": (6, 150, True),
    "error": (6, 90, True),
    "happy": (8, 70, False),
    "sleeping": (6, 200, True),
}


def _hex(value: str, alpha: int = 255) -> tuple[int, int, int, int]:
    value = value.lstrip("#")
    return (
        int(value[0:2], 16),
        int(value[2:4], 16),
        int(value[4:6], 16),
        alpha,
    )


def _draw_z_pixels(d: ImageDraw.ImageDraw, x: int, y: int, colour) -> None:
    """在像素画里画一个小 z（4x5）。"""
    for i in range(4):
        d.point((x + i, y), fill=colour)
        d.point((x + i, y + 4), fill=colour)
    d.point((x + 2, y + 1), fill=colour)
    d.point((x + 1, y + 2), fill=colour)
    d.point((x, y + 3), fill=colour)


def _draw_z(d: ImageDraw.ImageDraw, x: float, y: float, k: int, colour) -> None:
    """在缩放的画布上画同一个 z（线条按 k 加粗）。"""
    w = max(1, int(round(k)))
    d.line([x, y, x + 4 * k, y], fill=colour, width=w)
    d.line([x + 4 * k, y, x, y + 5 * k], fill=colour, width=w)
    d.line([x, y + 5 * k, x + 4 * k, y + 5 * k], fill=colour, width=w)


# --------------------------------------------------------------------------
# 靛蓝小鲸：像素画，侧面朝右
# --------------------------------------------------------------------------

WHALE_W, WHALE_H = 44, 36
WHALE_BODY = _hex("#5C63B4")
WHALE_BELLY = _hex("#B9BFF0")
WHALE_FIN = _hex("#474D96")
WHALE_PUPIL = _hex("#161A2E")
WHALE_WHITE = _hex("#FFFFFF")
WHALE_BLUSH = _hex("#F0A0B8")
WHALE_SPOUT = _hex("#CBD1F7")
WHALE_ALERT = _hex("#E8555E")


def _whale_frame(bob: int = 0, blink: bool = False, tail: int = 0, eyes: str = "open") -> Image.Image:
    img = Image.new("RGBA", (WHALE_W, WHALE_H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    y = bob
    # 尾巴（左边那一片），tip 上下摆
    d.polygon(
        [(10, 21 + y), (3, 16 + y + tail), (4, 25 + y - tail), (10, 23 + y)],
        fill=WHALE_FIN,
    )
    # 身体
    d.ellipse([8, 14 + y, 36, 30 + y], fill=WHALE_BODY)
    # 肚皮
    d.ellipse([11, 23 + y, 34, 30 + y], fill=WHALE_BELLY)
    # 侧鳍
    d.ellipse([16, 22 + y, 22, 27 + y], fill=WHALE_FIN)
    # 眼睛
    if eyes == "closed" or blink:
        d.rectangle([27, 19 + y, 30, 19 + y], fill=WHALE_PUPIL)
    elif eyes == "happy":
        d.line([(27, 20 + y), (28, 18 + y)], fill=WHALE_PUPIL)
        d.line([(28, 18 + y), (30, 20 + y)], fill=WHALE_PUPIL)
    elif eyes == "dizzy":
        d.line([(27, 18 + y), (30, 21 + y)], fill=WHALE_PUPIL)
        d.line([(30, 18 + y), (27, 21 + y)], fill=WHALE_PUPIL)
    else:
        d.rectangle([27, 18 + y, 30, 21 + y], fill=WHALE_WHITE)
        d.rectangle([28, 19 + y, 29, 20 + y], fill=WHALE_PUPIL)
    # 腮红
    d.rectangle([25, 23 + y, 26, 23 + y], fill=WHALE_BLUSH)
    return img


def _whale_anim(action: str, index: int, total: int) -> Image.Image:
    phase = index / total
    bob = -1 if index in (2, 3) else 0
    tail = 2 if index % 2 == 0 else -1
    if action == "idle":
        img = _whale_frame(bob=bob, tail=tail, blink=index in (5, 6))
        d = ImageDraw.Draw(img)
        # 换气：第 2、3、4 帧顶上冒一口水
        if index in (2, 3, 4):
            top = 14 + bob - 4 - (index - 2)
            d.rectangle([23, top, 24, top + 2], fill=WHALE_SPOUT)
            d.rectangle([21, top + 2, 22, top + 3], fill=WHALE_SPOUT)
            d.rectangle([26, top + 2, 27, top + 3], fill=WHALE_SPOUT)
        return img
    if action == "thinking":
        img = _whale_frame(bob=bob, tail=tail, eyes="open")
        d = ImageDraw.Draw(img)
        # 右上角一个浅色的思绪泡，里面三个点一个一个亮起来
        d.rounded_rectangle([30, 3, 43, 13], radius=4, fill=_hex("#FFFFFF", 225))
        d.ellipse([28, 9, 32, 13], fill=_hex("#FFFFFF", 225))
        for i in range(3):
            lit = i <= index % 4
            colour = WHALE_PUPIL if lit else _hex("#B4B9E8")
            bx = 32 + i * 4
            by = 6 - (1 if lit and (index + i) % 3 == 0 else 0)
            d.rectangle([bx, by, bx + 2, by + 2], fill=colour)
        return img
    if action == "attention":
        img = _whale_frame(bob=bob, tail=tail)
        d = ImageDraw.Draw(img)
        # 头顶一个感叹号，一亮一暗
        colour = WHALE_ALERT if index % 2 == 0 else _hex("#F4B3B7")
        d.rectangle([21, 4, 23, 11], fill=colour)
        d.rectangle([21, 13, 23, 15], fill=colour)
        return img
    if action == "error":
        shift = (1, -1, 0, 1, -1, 0)[index % 6]
        img = _whale_frame(bob=bob, tail=tail, eyes="dizzy")
        d = ImageDraw.Draw(img)
        d.rectangle([21 + shift, 5, 23 + shift, 10], fill=WHALE_ALERT)
        d.rectangle([21 + shift, 12, 23 + shift, 14], fill=WHALE_ALERT)
        return img
    if action == "happy":
        # 跳一下：先起跳再落地
        lift = (0, -2, -4, -5, -4, -2, 0, 0)[index]
        img = _whale_frame(bob=lift, tail=3, eyes="happy")
        d = ImageDraw.Draw(img)
        spark = _hex("#F2C14E") if index % 2 == 0 else _hex("#F6DB96")
        for sx, sy in ((6, 10), (37, 12), (33, 6)):
            if index >= 3:
                d.rectangle([sx, sy + lift, sx + 1, sy + 1 + lift], fill=spark)
        return img
    if action == "sleeping":
        img = _whale_frame(bob=1 if index in (2, 3, 4) else 0, tail=0, eyes="closed")
        d = ImageDraw.Draw(img)
        # 上面飘两个 z
        drift = index // 2
        for i, (zx, zy) in enumerate(((32, 10), (37, 4))):
            _draw_z_pixels(d, zx - drift, zy - drift - i, _hex("#6E76C4"))
        return img
    raise ValueError(action)


# --------------------------------------------------------------------------
# 小像素鱼：像素画，侧面朝左（尾巴在右）
# --------------------------------------------------------------------------

FISH_W, FISH_H = 40, 32
FISH_BODY = _hex("#4FB3A8")
FISH_BELLY = _hex("#D6F1EB")
FISH_FIN = _hex("#F2A25C")
FISH_PUPIL = _hex("#152B2A")
FISH_WHITE = _hex("#FFFFFF")
FISH_ALERT = _hex("#E8555E")
FISH_BLUSH = _hex("#F0A0B8")


def _fish_frame(bob: int = 0, tail: int = 0, eyes: str = "open") -> Image.Image:
    img = Image.new("RGBA", (FISH_W, FISH_H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    y = bob
    # 尾巴（右边），尖角上下摆
    d.polygon(
        [(28, 19 + y), (36, 14 + y + tail), (36, 24 + y - tail), (28, 21 + y)],
        fill=FISH_FIN,
    )
    # 上鳍
    d.polygon([(15, 13 + y), (19, 7 + y), (24, 13 + y)], fill=FISH_FIN)
    # 身体
    d.ellipse([5, 12 + y, 31, 27 + y], fill=FISH_BODY)
    # 肚皮
    d.ellipse([8, 21 + y, 29, 27 + y], fill=FISH_BELLY)
    # 眼睛
    if eyes == "closed":
        d.rectangle([11, 18 + y, 14, 18 + y], fill=FISH_PUPIL)
    elif eyes == "happy":
        d.line([(11, 19 + y), (12, 17 + y)], fill=FISH_PUPIL)
        d.line([(12, 17 + y), (14, 19 + y)], fill=FISH_PUPIL)
    elif eyes == "dizzy":
        d.line([(11, 17 + y), (14, 20 + y)], fill=FISH_PUPIL)
        d.line([(14, 17 + y), (11, 20 + y)], fill=FISH_PUPIL)
    else:
        d.rectangle([11, 17 + y, 14, 20 + y], fill=FISH_WHITE)
        d.rectangle([12, 18 + y, 13, 19 + y], fill=FISH_PUPIL)
    d.rectangle([9, 22 + y, 10, 22 + y], fill=FISH_BLUSH)
    return img


def _fish_anim(action: str, index: int, total: int) -> Image.Image:
    bob = -1 if index in (2, 3, 4) else 0
    tail = 3 if index % 2 == 0 else -2
    if action == "idle":
        img = _fish_frame(bob=bob, tail=tail, eyes="open")
        d = ImageDraw.Draw(img)
        if index in (3, 4, 5):
            # 吐泡泡
            d.ellipse([32, 6 - (index - 3) * 2, 34, 8 - (index - 3) * 2], outline=FISH_BELLY)
        return img
    if action == "thinking":
        img = _fish_frame(bob=bob, tail=tail)
        d = ImageDraw.Draw(img)
        # 左上角一个浅色思绪泡
        d.rounded_rectangle([2, 2, 15, 12], radius=4, fill=_hex("#FFFFFF", 225))
        for i in range(3):
            lit = i <= index % 4
            colour = FISH_PUPIL if lit else _hex("#A8D8D2")
            bx = 4 + i * 4
            by = 5 - (1 if lit and (index + i) % 3 == 0 else 0)
            d.rectangle([bx, by, bx + 2, by + 2], fill=colour)
        return img
    if action == "attention":
        img = _fish_frame(bob=bob, tail=tail)
        d = ImageDraw.Draw(img)
        colour = FISH_ALERT if index % 2 == 0 else _hex("#F4B3B7")
        d.rectangle([19, 3, 21, 10], fill=colour)
        d.rectangle([19, 12, 21, 14], fill=colour)
        return img
    if action == "error":
        shift = (1, -1, 0, 1, -1, 0)[index % 6]
        img = _fish_frame(bob=bob, tail=tail, eyes="dizzy")
        d = ImageDraw.Draw(img)
        d.rectangle([17 + shift, 4, 19 + shift, 9], fill=FISH_ALERT)
        d.rectangle([17 + shift, 11, 19 + shift, 13], fill=FISH_ALERT)
        return img
    if action == "happy":
        lift = (0, -2, -4, -5, -4, -2, 0, 0)[index]
        img = _fish_frame(bob=lift, tail=3, eyes="happy")
        d = ImageDraw.Draw(img)
        spark = _hex("#F2C14E") if index % 2 == 0 else _hex("#F6DB96")
        for sx, sy in ((4, 8), (34, 9), (30, 4)):
            if index >= 3:
                d.rectangle([sx, sy + lift, sx + 1, sy + 1 + lift], fill=spark)
        return img
    if action == "sleeping":
        img = _fish_frame(bob=1 if index in (2, 3, 4) else 0, tail=0, eyes="closed")
        d = ImageDraw.Draw(img)
        drift = index // 2
        for i, (zx, zy) in enumerate(((30, 9), (34, 3))):
            _draw_z_pixels(d, zx - drift, zy - drift - i, _hex("#4E9A92"))
        return img
    raise ValueError(action)


# --------------------------------------------------------------------------
# 云朵团：非像素画，画大四倍再缩回来（边缘光滑）
# --------------------------------------------------------------------------

CLOUD_W, CLOUD_H = 48, 36
CLOUD_SCALE = 2  # 表格像素 / 美术像素
CLOUD_SUPERSAMPLE = 4
CLOUD_BODY = _hex("#C7CCF2")
CLOUD_SHADE = _hex("#A7AEE8")
CLOUD_HILIGHT = _hex("#E7EAFB")
CLOUD_EYE = _hex("#2A2E4A")
CLOUD_BLUSH = _hex("#F2AABF")
CLOUD_ALERT = _hex("#E8555E")


def _cloud_canvas() -> tuple[Image.Image, ImageDraw.ImageDraw, int]:
    k = CLOUD_SCALE * CLOUD_SUPERSAMPLE
    img = Image.new("RGBA", (CLOUD_W * k, CLOUD_H * k), (0, 0, 0, 0))
    return img, ImageDraw.Draw(img), k


def _cloud_silhouette(
    d: ImageDraw.ImageDraw, k: int, dy: float, colour
) -> None:
    """四个圆叠出来的云朵剪影（底部也是圆的，不是方块）。"""
    for cx, cy, r in ((16, 21, 8.0), (24, 16, 10.0), (32, 21, 8.0), (24, 22, 8.0)):
        d.ellipse(
            [
                (cx - r) * k,
                (cy + dy - r) * k,
                (cx + r) * k,
                (cy + dy + r) * k,
            ],
            fill=colour,
        )


def _cloud_body(d: ImageDraw.ImageDraw, k: int, dy: int) -> None:
    # 先画下沉一点的剪影当底部阴影，再把本体盖上去。
    _cloud_silhouette(d, k, dy + 1.2, CLOUD_SHADE)
    _cloud_silhouette(d, k, dy, CLOUD_BODY)
    # 高光
    d.ellipse([15 * k, (9 + dy) * k, 23 * k, (17 + dy) * k], fill=CLOUD_HILIGHT)


def _cloud_frame(bob: int = 0, eyes: str = "open") -> Image.Image:
    img, d, k = _cloud_canvas()
    _cloud_body(d, k, bob)
    eye_r = 1.6
    eye_y = 22 + bob
    for cx in (20, 28):
        if eyes == "closed":
            d.line([(cx - 2) * k, eye_y * k, (cx + 2) * k, eye_y * k], fill=CLOUD_EYE, width=int(1.2 * k))
        elif eyes == "happy":
            d.arc(
                [(cx - 2) * k, (eye_y - 2) * k, (cx + 2) * k, (eye_y + 2) * k],
                start=200,
                end=340,
                fill=CLOUD_EYE,
                width=int(1.2 * k),
            )
        elif eyes == "dizzy":
            d.line([(cx - 2) * k, (eye_y - 2) * k, (cx + 2) * k, (eye_y + 2) * k], fill=CLOUD_EYE, width=int(1.2 * k))
            d.line([(cx + 2) * k, (eye_y - 2) * k, (cx - 2) * k, (eye_y + 2) * k], fill=CLOUD_EYE, width=int(1.2 * k))
        else:
            d.ellipse(
                [(cx - eye_r) * k, (eye_y - eye_r) * k, (cx + eye_r) * k, (eye_y + eye_r) * k],
                fill=CLOUD_EYE,
            )
    # 腮红
    for cx in (15, 33):
        d.ellipse([(cx - 2) * k, (25.5 + bob) * k, (cx + 2) * k, (27.5 + bob) * k], fill=CLOUD_BLUSH)
    return img.resize((CLOUD_W * CLOUD_SCALE, CLOUD_H * CLOUD_SCALE), Image.LANCZOS)


def _cloud_anim(action: str, index: int, total: int) -> Image.Image:
    bob = -1 if index in (2, 3, 4) else 0
    if action == "idle":
        return _cloud_frame(bob=bob, eyes="open")
    if action == "thinking":
        img = _cloud_frame(bob=bob)
        d = ImageDraw.Draw(img)
        k = CLOUD_SCALE
        # 右上角一个浅色思绪泡（深色主题上也看得见）
        d.rounded_rectangle(
            [31 * k, 1 * k, 46 * k, 12 * k],
            radius=5 * k,
            fill=_hex("#FFFFFF", 230),
        )
        for i in range(3):
            lit = i <= index % 4
            cx = 34 + i * 4
            cy = 6 - (1 if lit and (index + i) % 3 == 0 else 0)
            r = 1.4
            d.ellipse(
                [(cx - r) * k, (cy - r) * k, (cx + r) * k, (cy + r) * k],
                fill=_hex("#3F4590") if lit else _hex("#B7BCE8"),
            )
        return img
    if action == "attention":
        img = _cloud_frame(bob=bob)
        d = ImageDraw.Draw(img)
        k = CLOUD_SCALE
        colour = CLOUD_ALERT if index % 2 == 0 else _hex("#F4B3B7")
        d.rounded_rectangle([23 * k, 2 * k, 25 * k, 9 * k], radius=k, fill=colour)
        d.ellipse([23 * k, 11 * k, 25 * k, 13 * k], fill=colour)
        return img
    if action == "error":
        shift = (1, -1, 0, 1, -1, 0)[index % 6]
        img = _cloud_frame(bob=bob, eyes="dizzy")
        d = ImageDraw.Draw(img)
        k = CLOUD_SCALE
        d.rounded_rectangle([(23 + shift) * k, 2 * k, (25 + shift) * k, 8 * k], radius=k, fill=CLOUD_ALERT)
        d.ellipse([(23 + shift) * k, 10 * k, (25 + shift) * k, 12 * k], fill=CLOUD_ALERT)
        return img
    if action == "happy":
        lift = (0, -1, -2, -3, -2, -1, 0, 0)[index]
        img = _cloud_frame(bob=lift, eyes="happy")
        d = ImageDraw.Draw(img)
        k = CLOUD_SCALE
        if index >= 3:
            for cx, cy in ((7, 12), (41, 13)):
                r = 1.4
                d.ellipse(
                    [(cx - r) * k, (cy + lift - r) * k, (cx + r) * k, (cy + lift + r) * k],
                    fill=_hex("#F2C14E"),
                )
        return img
    if action == "sleeping":
        img = _cloud_frame(bob=1 if index in (2, 3, 4) else 0, eyes="closed")
        d = ImageDraw.Draw(img)
        k = CLOUD_SCALE
        drift = index // 2
        for i, (zx, zy) in enumerate(((38, 12), (43, 6))):
            _draw_z(d, (zx - drift) * k, (zy - drift - i) * k, k, _hex("#5A61A8"))
        return img
    raise ValueError(action)


# --------------------------------------------------------------------------
# 组装
# --------------------------------------------------------------------------

PETS = [
    {
        "id": "indigo-whale",
        "name": "靛蓝小鲸",
        "canvas": (WHALE_W, WHALE_H),
        "anchor": (22, 30),
        "contentBox": (8, 14, 28, 16),
        "pixelArt": True,
        "scale": 1,
        "draw": _whale_anim,
    },
    {
        "id": "pixel-fish",
        "name": "小像素鱼",
        "canvas": (FISH_W, FISH_H),
        "anchor": (18, 26),
        "contentBox": (5, 12, 26, 15),
        "pixelArt": True,
        "scale": 1,
        "draw": _fish_anim,
    },
    {
        "id": "cloud-puff",
        "name": "云朵团",
        "canvas": (CLOUD_W, CLOUD_H),
        "anchor": (24, 30),
        "contentBox": (7, 6, 34, 24),
        "pixelArt": False,
        "scale": CLOUD_SCALE,
        "draw": _cloud_anim,
    },
]


def build_pack(spec: dict) -> dict:
    width, height = spec["canvas"]
    scale = spec["scale"]
    animations = {}
    states = {}
    folder = os.path.join(OUT_ROOT, spec["id"])
    os.makedirs(folder, exist_ok=True)
    for action, (count, ms, loop) in ANIMATIONS.items():
        frames = [spec["draw"](action, i, count) for i in range(count)]
        sheet_name = f"{action}.png"
        cell_w, cell_h = width * scale, height * scale
        sheet = Image.new("RGBA", (cell_w * count, cell_h), (0, 0, 0, 0))
        for i, frame in enumerate(frames):
            if frame.size != (cell_w, cell_h):
                frame = frame.resize((cell_w, cell_h), Image.LANCZOS)
            sheet.paste(frame, (i * cell_w, 0))
        sheet.save(os.path.join(folder, sheet_name))
        animations[action] = {
            "sheet": sheet_name,
            "frameW": cell_w,
            "frameH": cell_h,
            "cols": count,
            "box": {"x": 0, "y": 0, "w": width, "h": height},
            "loop": loop,
            "frames": [{"i": i, "ms": ms} for i in range(count)],
        }
        states[action] = [action]
    x, y, w, h = spec["contentBox"]
    return {
        "schema": 1,
        "id": spec["id"],
        "name": spec["name"],
        "author": "Deeplink",
        "license": "随 Deeplink 一起发布",
        "source": "tool/make_pets.py 生成",
        "pixelArt": spec["pixelArt"],
        "scale": scale,
        "canvas": {"w": width, "h": height},
        "anchor": {"x": spec["anchor"][0], "baseline": spec["anchor"][1]},
        "contentBox": {"x": x, "y": y, "w": w, "h": h},
        "animations": animations,
        "states": states,
    }


def main() -> None:
    for spec in PETS:
        pack = build_pack(spec)
        path = os.path.join(OUT_ROOT, spec["id"], "pack.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(pack, handle, ensure_ascii=False, indent=2)
            handle.write("\n")
        print(f"wrote {spec['id']} -> {os.path.relpath(path, os.getcwd())}")


if __name__ == "__main__":
    main()
