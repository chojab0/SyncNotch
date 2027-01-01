#!/usr/bin/env python3
"""SyncNotch 앱 아이콘 생성 (1024px 원본 → macOS AppIcon.appiconset 전체 크기).

- 어두운 스쿼클 배경 + 민트 글로우
- 화면 상단에서 매달린 검은 노치 (민트 림라이트)
- 노치 아래 6캡슐 스펙트럼 (민트 → 블루 그라데이션)
"""
import os
from PIL import Image, ImageDraw, ImageFilter, ImageChops

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ICONSET = os.path.join(ROOT, "Resources", "Assets.xcassets", "AppIcon.appiconset")
PREVIEW = os.path.join(ROOT, "..", "tmp", "syncnotch_icon_preview.png")

S = 1024


def rounded_mask(size, box, radius):
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    d.rounded_rectangle(box, radius=radius, fill=255)
    return mask


def vertical_gradient(size, top, bottom):
    img = Image.new("RGB", (size, size), top)
    px = img.load()
    for y in range(size):
        t = y / max(1, size - 1)
        r = int(top[0] + (bottom[0] - top[0]) * t)
        g = int(top[1] + (bottom[1] - top[1]) * t)
        b = int(top[2] + (bottom[2] - top[2]) * t)
        for x in range(size):
            px[x, y] = (r, g, b)
    return img


def build_base():
    # 스쿼클(둥근 사각형) 마스크 — macOS 아이콘 여백(약 100px) 포함
    margin = 92
    box = (margin, margin, S - margin, S - margin)
    radius = 190
    mask = rounded_mask(S, box, radius)

    bg = vertical_gradient(S, (34, 34, 48), (9, 9, 14)).convert("RGBA")

    # 민트 글로우 (아래쪽 은은하게)
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse((330, 560, 900, 1060), fill=(52, 245, 165, 90))
    glow = glow.filter(ImageFilter.GaussianBlur(120))
    bg = Image.alpha_composite(bg, glow)

    # 보라빛 보조 글로우 (왼쪽 위)
    glow2 = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd2 = ImageDraw.Draw(glow2)
    gd2.ellipse((100, 100, 600, 560), fill=(94, 92, 230, 70))
    glow2 = glow2.filter(ImageFilter.GaussianBlur(140))
    bg = Image.alpha_composite(bg, glow2)

    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(bg, (0, 0), mask)

    d = ImageDraw.Draw(out)

    # 화면 상단 바 + 노치 실루엣
    notch_w = 420
    notch_h = 132
    nx0 = (S - notch_w) // 2
    ny0 = margin - 4
    # 노치 림라이트(민트)
    rim = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rim)
    rd.rounded_rectangle((nx0 - 6, ny0 - 40, nx0 + notch_w + 6, ny0 + notch_h + 10), radius=58, fill=(52, 245, 165, 150))
    rim = rim.filter(ImageFilter.GaussianBlur(16))
    out = Image.alpha_composite(out, rim)

    d = ImageDraw.Draw(out)
    # 검은 노치: 위는 flush, 아래 두 모서리만 둥글게 (둥근 사각형 + 위쪽 덮개)
    d.rounded_rectangle((nx0, ny0 - 60, nx0 + notch_w, ny0 + notch_h), radius=42, fill=(0, 0, 0, 255))
    d.rectangle((nx0, ny0 - 70, nx0 + notch_w, ny0 + 20), fill=(0, 0, 0, 255))

    # 노치 안쪽: 왼쪽 미니 앨범 아트, 오른쪽 미니 스펙트럼
    art_x, art_y, art_s = nx0 + 44, ny0 + 28, 54
    art = vertical_gradient(art_s, (255, 214, 10), (10, 132, 255)).convert("RGBA")
    amask = rounded_mask(art_s, (0, 0, art_s - 1, art_s - 1), 14)
    out.paste(art, (art_x, art_y), amask)

    mini_bars = [18, 30, 42, 42, 30, 18]
    bx = nx0 + notch_w - 44 - (6 * 8 + 5 * 7)
    base_y = ny0 + 84
    for i, h in enumerate(mini_bars):
        x = bx + i * (8 + 7)
        d.rounded_rectangle((x, base_y - h, x + 8, base_y), radius=4, fill=(255, 255, 255, 235))

    # 큰 6캡슐 스펙트럼 (민트 → 블루)
    bars = [150, 250, 352, 352, 250, 150]
    bw, gap = 46, 30
    total_w = 6 * bw + 5 * gap
    start_x = (S - total_w) // 2
    bottom_y = margin + 824 - 170
    spectrum = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(spectrum)
    for i, h in enumerate(bars):
        x = start_x + i * (bw + gap)
        y0 = bottom_y - h
        sd.rounded_rectangle((x, y0, x + bw, bottom_y), radius=bw // 2, fill=(255, 255, 255, 255))

    # 스펙트럼 그라데이션 (위 민트 → 아래 블루) 마스크 적용
    grad = vertical_gradient(S, (52, 245, 165), (10, 132, 255)).convert("RGBA")
    alpha = spectrum.split()[3]
    grad.putalpha(alpha)
    # 글로우
    sglow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sglow.paste(grad, (0, 0), alpha)
    sglow = sglow.filter(ImageFilter.GaussianBlur(34))
    out = Image.alpha_composite(out, sglow)
    out = Image.alpha_composite(out, grad)

    # 윗면 하이라이트 테두리 (얇게)
    border = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bd = ImageDraw.Draw(border)
    bd.rounded_rectangle(box, radius=radius, outline=(255, 255, 255, 46), width=5)
    out = Image.alpha_composite(out, border)

    # 스쿼클 바깥으로 삐져나온 부분(노치 림라이트 등)을 마스크로 깔끔하게 잘라낸다
    out.putalpha(ImageChops.multiply(out.split()[3], mask))
    return out


def main():
    os.makedirs(ICONSET, exist_ok=True)
    icon = build_base()
    icon.save(os.path.join(ICONSET, "icon_512x512@2x.png"))

    sizes = {
        "icon_16x16.png": 16,
        "icon_16x16@2x.png": 32,
        "icon_32x32.png": 32,
        "icon_32x32@2x.png": 64,
        "icon_128x128.png": 128,
        "icon_128x128@2x.png": 256,
        "icon_256x256.png": 256,
        "icon_256x256@2x.png": 512,
        "icon_512x512.png": 512,
    }
    for name, size in sizes.items():
        icon.resize((size, size), Image.LANCZOS).save(os.path.join(ICONSET, name))

    os.makedirs(os.path.dirname(PREVIEW), exist_ok=True)
    icon.resize((512, 512), Image.LANCZOS).save(PREVIEW)
    print("icons written:", len(sizes) + 1)


if __name__ == "__main__":
    main()
