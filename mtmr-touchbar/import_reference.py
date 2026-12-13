#!/usr/bin/env python3
"""
Convierte la imagen de referencia (src_link.webp) en el asset de la Touch Bar.

Decisiones:
- El original ya viene remuestreado (no es un escalado entero de un sprite
  pequeno: probamos k=13..17 y ninguno devuelve una rejilla limpia), asi que no
  tiene sentido "recuperar" pixeles: se reduce con LANCZOS y se le da un
  unsharp suave para que no se vea lavado.
- Fondo negro OPACO: la Touch Bar es negra, asi que el cuadrado se funde solo y
  no hay halos de transparencia en el contorno. Para alfa transparente:
  TRANSPARENT = True.
- 48x48 px con dpi=144 -> NSImage lo mide como 24x24 pt (cabe en los ~30 pt de
  la barra; con 64 px se mediria 64 pt y se recortaria).

Uso:  python3 import_reference.py
"""

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

SRC = "src_link.webp"
OUT = "link-touchbar.png"
TARGET = 48          # px (= 24 pt a 144 dpi)
TRANSPARENT = False  # True -> fondo alfa 0 (por si algun dia se usa con borde)


def load_reference() -> Image.Image:
    img = Image.open(SRC).convert("RGB")
    # recorta el margen negro alrededor del dibujo
    a = np.array(img).max(axis=2)
    ys, xs = np.where(a > 40)
    return img.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))


def build(img: Image.Image) -> Image.Image:
    w = max(1, round(img.width * TARGET / img.height))
    small = img.resize((w, TARGET), Image.LANCZOS)
    small = small.filter(ImageFilter.UnsharpMask(radius=1.0, percent=140, threshold=2))
    small = ImageEnhance.Contrast(small).enhance(1.08)

    if TRANSPARENT:
        a = np.array(small).astype(np.float32)
        lum = a.max(axis=2)
        alpha = np.clip((lum - 8) / 18.0, 0, 1) * 255
        small = Image.fromarray(np.dstack([a, alpha]).astype(np.uint8), "RGBA")
        base = Image.new("RGBA", (TARGET, TARGET), (0, 0, 0, 0))
    else:
        small = small.convert("RGB")
        base = Image.new("RGB", (TARGET, TARGET), (0, 0, 0))

    base.paste(small, ((TARGET - w) // 2, 0), small if small.mode == "RGBA" else None)
    return base


def main() -> None:
    art = build(load_reference())
    art.save(OUT, dpi=(144, 144))
    art.resize((TARGET * 8, TARGET * 8), Image.NEAREST).save("preview_x8.png")
    print(OUT, art.size, art.mode)


if __name__ == "__main__":
    main()
