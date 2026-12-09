#!/usr/bin/env python3
"""Build App Store header, search-results, and iPhone Duo screenshots from real UI captures."""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[1]
SHOTS = ROOT / "screenshots"
REAL = SHOTS / "PARA_CONNECT" / "upload_1284x2778"
DASH_A = SHOTS / "pt-BR" / "iphone-6.7" / "08_sono_watch.png"
DASH_B = SHOTS / "pt-BR" / "iphone-6.7" / "07_sono_manual.png"
ICON = ROOT.parent / "HealthFit" / "HealthFit" / "Assets.xcassets" / "AppIcon.appiconset" / "AppIcon.png"

OUT_CREATIVE = SHOTS / "creative"
OUT_DUO_OUTER = SHOTS / "iphone-duo" / "outer_1398x2034"
OUT_DUO_INNER = SHOTS / "iphone-duo" / "inner_2007x2853"

BG = (8, 12, 11)
GREEN = (51, 217, 46)
WHITE = (245, 250, 247)
MUTED = (170, 186, 178)

REAL_FILES = [
    ("01_inicio.png", DASH_A if DASH_A.exists() else REAL / "01_inicio.png"),
    ("02_treinos.png", REAL / "02_treinos.png"),
    ("03_treino_ativo.png", REAL / "03_treino_ativo.png"),
    ("04_nutricao.png", REAL / "04_nutricao.png"),
    ("05_iassistente.png", REAL / "05_iassistente.png"),
    ("06_perfil.png", REAL / "06_watch_ou_corrida.png"),
]


def font(size: int, bold: bool = False) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    paths = [
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold else "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ]
    for p in paths:
        try:
            return ImageFont.truetype(p, size=size)
        except OSError:
            continue
    return ImageFont.load_default()


def rgb(img: Image.Image) -> Image.Image:
    if img.mode == "RGB":
        return img
    if img.mode in ("RGBA", "LA"):
        base = Image.new("RGB", img.size, BG)
        base.paste(img, mask=img.split()[-1])
        return base
    return img.convert("RGB")


def cover(img: Image.Image, size: tuple[int, int]) -> Image.Image:
    img = rgb(img)
    tw, th = size
    scale = max(tw / img.width, th / img.height)
    nw, nh = int(img.width * scale), int(img.height * scale)
    img = img.resize((nw, nh), Image.Resampling.LANCZOS)
    left = (nw - tw) // 2
    top = max(0, int((nh - th) * 0.12))
    return img.crop((left, top, left + tw, top + th))


def rounded(img: Image.Image, radius: int) -> Image.Image:
    img = rgb(img).convert("RGBA")
    mask = Image.new("L", img.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, img.width, img.height), radius=radius, fill=255)
    img.putalpha(mask)
    return img


def phone_mock(screenshot: Image.Image, screen_h: int, tilt: float = 0) -> Image.Image:
    bezel = max(14, screen_h // 42)
    island_h = max(18, screen_h // 38)
    screen_w = int(screen_h * screenshot.width / screenshot.height)
    screen = cover(screenshot, (screen_w, screen_h)).convert("RGBA")
    screen = rounded(screen, radius=max(28, screen_h // 28))
    w = screen_w + bezel * 2
    h = screen_h + bezel * 2
    device = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(device)
    d.rounded_rectangle((0, 0, w - 1, h - 1), radius=max(40, screen_h // 18), fill=(12, 14, 16, 255))
    d.rounded_rectangle((3, 3, w - 4, h - 4), radius=max(36, screen_h // 19), fill=(22, 24, 26, 255))
    device.paste(screen, (bezel, bezel), screen)
    island_w = int(screen_w * 0.28)
    ix = (w - island_w) // 2
    iy = bezel + 10
    d.rounded_rectangle((ix, iy, ix + island_w, iy + island_h), radius=island_h // 2, fill=(8, 8, 10, 255))
    if abs(tilt) > 0.1:
        device = device.rotate(tilt, resample=Image.Resampling.BICUBIC, expand=True)
    return device


def backdrop(size: tuple[int, int]) -> Image.Image:
    w, h = size
    img = Image.new("RGB", size, BG)
    overlay = Image.new("RGB", size, BG)
    d = ImageDraw.Draw(overlay)
    cx, cy = int(w * 0.55), int(h * 0.48)
    for i, color in enumerate(((18, 48, 28), (12, 32, 22), (8, 18, 14))):
        r = int(min(w, h) * (0.72 - i * 0.16))
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=color)
    overlay = overlay.filter(ImageFilter.GaussianBlur(90))
    return Image.blend(img, overlay, 0.85)


def draw_brand(canvas: Image.Image, icon: Image.Image, x: int, y: int, scale: int) -> None:
    icon_s = rgb(icon).resize((scale, scale), Image.Resampling.LANCZOS)
    icon_s = rounded(icon_s, radius=scale // 5)
    canvas.paste(icon_s, (x, y), icon_s)
    d = ImageDraw.Draw(canvas)
    d.text((x + scale + 28, y + scale * 0.18), "HealthFit", font=font(int(scale * 0.42), True), fill=WHITE)
    d.text((x + scale + 28, y + scale * 0.62), "Treino, sono e nutrição", font=font(int(scale * 0.16)), fill=MUTED)


def composite_duo(size: tuple[int, int], left: Image.Image, right: Image.Image, screen_h: int) -> Image.Image:
    canvas = backdrop(size).convert("RGBA")
    icon = Image.open(ICON)
    brand_scale = max(96, size[1] // 8)
    draw_brand(canvas, icon, 80, max(40, size[1] // 18), brand_scale)

    p1 = phone_mock(left, screen_h=screen_h, tilt=-6)
    p2 = phone_mock(right, screen_h=screen_h, tilt=7)
    gap = 36
    total_w = p1.width + p2.width + gap
    start_x = size[0] - total_w - 80
    start_y = size[1] - max(p1.height, p2.height) - 40
    if start_x < 80:
        start_x = 80
    if start_y < brand_scale + 80:
        start_y = brand_scale + 60
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    for phone, ox in ((p1, start_x), (p2, start_x + p1.width + gap)):
        sd.ellipse(
            (ox + 40, start_y + phone.height - 50, ox + phone.width - 40, start_y + phone.height + 30),
            fill=(0, 0, 0, 90),
        )
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    canvas = Image.alpha_composite(canvas, shadow)
    canvas.paste(p1, (start_x, start_y), p1)
    canvas.paste(p2, (start_x + p1.width + gap, start_y - 20), p2)
    return rgb(canvas)


def save_jpeg(img: Image.Image, path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    rgb(img).save(path, format="JPEG", quality=92, optimize=True, subsampling=0)
    print("wrote", path, img.size)


def main() -> None:
    left = Image.open(DASH_A if DASH_A.exists() else DASH_B)
    right = Image.open(REAL / "02_treinos.png")
    extra = Image.open(REAL / "03_treino_ativo.png")

    header = composite_duo((3840, 1646), left, extra, screen_h=1280)
    save_jpeg(header, OUT_CREATIVE / "header_3840x1646.jpg")

    search = composite_duo((3840, 2560), left, right, screen_h=1680)
    save_jpeg(search, OUT_CREATIVE / "search_3840x2560.jpg")

    for name, src in REAL_FILES:
        src_path = Path(src)
        if not src_path.exists():
            print("missing", src_path)
            continue
        shot = Image.open(src_path)
        save_jpeg(cover(shot, (1398, 2034)), OUT_DUO_OUTER / name)
        save_jpeg(cover(shot, (2007, 2853)), OUT_DUO_INNER / name)


if __name__ == "__main__":
    main()
