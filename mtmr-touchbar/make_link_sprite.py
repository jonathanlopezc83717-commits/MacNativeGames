#!/usr/bin/env python3
"""
Genera el sprite pixel-art del heroe para el item "cpu" de MTMR.

Salidas:
  link64.png        64x64  (arte fuente, 4x sobre rejilla de 16x16)
  link-touchbar.png 48x48  con dpi=144  -> NSImage lo mide como 24x24 pt,
                            que es justo lo que cabe en la Touch Bar (~30 pt).

Uso:  python3 make_link_sprite.py
"""

from PIL import Image

# --- rejilla 16x16 -----------------------------------------------------------
# .  transparente      K  contorno           G  tunica           g  tunica sombra
# S  piel              s  piel sombra        H  pelo             h  pelo sombra
# B  cuero (cinturon)  Y  dorado
SPRITE = [
    "................",
    ".....KKKKK......",
    "....KGGGGGK.....",
    "...KGGGGGGGK....",
    "...KGGGGGGGK....",
    "...KHHSSSHHK....",
    "...KHSSKSSHK....",
    "....KSSSSSK.....",
    "....KKSSSKK.....",
    "...KGGGGGGGK....",
    "..KGGGYYGGGGK...",
    "..KGGGGGGGGGK...",
    "...KBBBBBBBK....",
    "...KGGGGGGGK....",
    "...KBBKKKBBK....",
    "....KK...KK.....",
]

PALETTE = {
    ".": (0, 0, 0, 0),
    "K": (20, 24, 15, 255),
    "G": (63, 163, 77, 255),
    "g": (46, 125, 50, 255),
    "S": (246, 203, 164, 255),
    "s": (217, 165, 121, 255),
    "H": (239, 199, 94, 255),
    "h": (201, 160, 63, 255),
    "B": (122, 78, 45, 255),
    "Y": (240, 194, 75, 255),
}


def build(scale: int, dpi: int) -> Image.Image:
    w = len(SPRITE[0])
    h = len(SPRITE)
    assert all(len(row) == w for row in SPRITE), "todas las filas deben medir 16"

    small = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    px = small.load()
    for y, row in enumerate(SPRITE):
        for x, ch in enumerate(row):
            px[x, y] = PALETTE[ch]

    return small.resize((w * scale, h * scale), Image.NEAREST)


if __name__ == "__main__":
    src = build(4, 72)          # 64x64, arte fuente
    src.save("link64.png")

    bar = build(3, 144)         # 48x48 @144dpi = 24x24 pt
    bar.save("link-touchbar.png", dpi=(144, 144))

    print("link64.png", src.size)
    print("link-touchbar.png", bar.size)
