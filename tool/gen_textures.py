"""Генерация «папирусных» текстур для приложения (parchment + wood).

Запуск: python tool/gen_textures.py
Результат: assets/textures/parchment.webp, assets/textures/wood.webp
"""
from __future__ import annotations

import numpy as np
from PIL import Image, ImageDraw

OUT = "assets/textures"


def fft_noise(h: int, w: int, sx: float, sy: float, seed: int) -> np.ndarray:
    """Периодический (бесшовный) шум: sx/sy — масштаб вдоль осей."""
    rng = np.random.default_rng(seed)
    spec = rng.normal(size=(h, w)) + 1j * rng.normal(size=(h, w))
    fy = np.fft.fftfreq(h)[:, None]
    fx = np.fft.fftfreq(w)[None, :]
    filt = np.exp(-((fx * sx) ** 2 + (fy * sy) ** 2))
    n = np.fft.ifft2(spec * filt).real
    return (n - n.min()) / (np.ptp(n) + 1e-9)


def parchment() -> Image.Image:
    w = h = 512
    rng = np.random.default_rng(7)
    base = np.empty((h, w, 3), float)
    base[...] = (241, 230, 207)

    # Крупные пятна выцветания и желтизны.
    mottle = fft_noise(h, w, 160, 160, 1)
    base += (mottle[..., None] - 0.5) * 22
    stain = fft_noise(h, w, 90, 90, 2)
    base -= np.clip(stain - 0.45, 0, 1)[..., None] * np.array([18, 24, 34])

    # Мелкое зерно бумаги.
    base += rng.normal(0, 2.4, (h, w, 1))

    # Понтифики (частые вертикальные линии) — как у верже.
    for x in range(0, w, 32):
        base[:, x : x + 1] -= 2.0

    # Волокна: короткие штрихи, у большинства вертикальные.
    fibers = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(fibers)
    for _ in range(6500):
        x, y = rng.uniform(0, w), rng.uniform(0, h)
        r = rng.random()
        ang = 90 if r < 0.55 else (rng.uniform(-12, 12) if r < 0.85 else rng.uniform(0, 180))
        length = rng.integers(2, 13)
        dx = np.cos(np.radians(ang)) * length
        dy = np.sin(np.radians(ang)) * length
        color = (118, 92, 55, int(rng.integers(5, 22)))
        for ox in (-w, 0, w):
            for oy in (-h, 0, h):
                d.line([(x + ox, y + oy), (x + ox + dx, y + oy + dy)], fill=color)

    # Пятна от воды/масла.
    yy, xx = np.mgrid[0:h, 0:w]
    for _ in range(9):
        cx, cy = rng.uniform(0, w), rng.uniform(0, h)
        radius = rng.uniform(35, 120)
        dx = np.minimum(abs(xx - cx), w - abs(xx - cx))
        dy = np.minimum(abs(yy - cy), h - abs(yy - cy))
        dist = np.sqrt(dx * dx + dy * dy)
        mask = np.exp(-((dist / radius) ** 2))
        base -= mask[..., None] * rng.uniform(3, 8) * np.array([1.0, 1.1, 1.3])

    img = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGB")
    img = img.convert("RGBA")
    img.alpha_composite(fibers)

    # Крошки/крупинки.
    crumbs = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(crumbs)
    for _ in range(2200):
        x, y = rng.uniform(0, w), rng.uniform(0, h)
        d.point((x, y), fill=(96, 74, 46, int(rng.integers(8, 30))))
    img.alpha_composite(crumbs)
    return img.convert("RGB")


def wood() -> Image.Image:
    w, h = 1920, 1200
    rng = np.random.default_rng(21)
    base = np.empty((h, w, 3), float)
    base[...] = (48, 37, 25)

    # Горизонтальные волокна: быстрая вариация по Y, плавная по X.
    grain = fft_noise(h, w, 260, 7, 31)
    base += (grain[..., None] - 0.5) * np.array([44, 36, 24])
    tone = fft_noise(h, w, 220, 180, 32)
    base += (tone[..., None] - 0.5) * 18

    # Сучки.
    yy, xx = np.mgrid[0:h, 0:w]
    for _ in range(3):
        cx, cy = rng.uniform(0, w), rng.uniform(0, h)
        radius = rng.uniform(38, 90)
        d = np.sqrt(((xx - cx) / (radius * 2.4)) ** 2 + ((yy - cy) / radius) ** 2)
        base -= np.exp(-(((d - 1.0) / 0.28) ** 2))[..., None] * 20
        base += np.exp(-(((d - 0.45) / 0.35) ** 2))[..., None] * 8

    # Стыки досок.
    for y0 in range(60, h, 250):
        for x in range(w):
            yy0 = y0 + int(3 * np.sin(x / 90.0 + y0 / 60.0))
            if 0 <= yy0 < h:
                base[max(0, yy0 - 1) : yy0 + 2, x] *= 0.62

    # Царапины.
    img = Image.fromarray(np.clip(base, 0, 255).astype(np.uint8), "RGB").convert("RGBA")
    scratches = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(scratches)
    for _ in range(120):
        x, y = rng.uniform(0, w), rng.uniform(0, h)
        length = rng.uniform(8, 120)
        d.line(
            [(x, y), (x + length, y + rng.uniform(-1.5, 1.5))],
            fill=(140, 120, 90, int(rng.integers(6, 26))),
            width=1,
        )
    img.alpha_composite(scratches)
    return img.convert("RGB")


if __name__ == "__main__":
    import os

    os.makedirs(OUT, exist_ok=True)
    parchment().save(f"{OUT}/parchment.webp", "WEBP", quality=92, method=6)
    wood().save(f"{OUT}/wood.webp", "WEBP", quality=88, method=6)
    print("ok")
