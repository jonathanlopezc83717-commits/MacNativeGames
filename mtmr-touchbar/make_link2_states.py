#!/usr/bin/env python3
"""
Estados del item "cpu" a partir del busto de Link (src_link2.webp).

  link-idle.png    <- ojos cerrados + "zzz" (2 tamanos): durmiendo
  link-sword.png   <- ojos abiertos + espada alzada

Ambos frames se reducen con el mismo pipeline y al mismo alto (44 px dentro de
un lienzo de 48), para que el personaje no cambie de tamano al alternar.

Uso:  python3 make_link2_states.py
"""

from PIL import Image, ImageDraw, ImageFilter
import numpy as np
from collections import deque

SRC = "src_link2.webp"
CANVAS = 48
ART_H = 44          # alto del dibujo; deja aire arriba para las zzz
DPI = (144, 144)

OUTLINE = (26, 20, 30, 255)
BLADE = (228, 234, 244, 255)
BLADE_HI = (255, 255, 255, 255)
GUARD = (240, 190, 70, 255)
GRIP = (112, 70, 42, 255)
SKIN = (247, 205, 170)
LID = (52, 32, 28, 255)
Z_COLOR = (232, 240, 255, 255)

# cajas de los ojos en el espacio nativo (deteccion por componentes oscuros)
EYE_BOXES = ((43, 42, 53, 58), (63, 43, 73, 54))


def extract_subject() -> Image.Image:
    """Quita el fondo gris y se queda con la figura principal."""
    im = Image.open(SRC).convert("RGB")
    a = np.array(im).astype(np.int16)
    h, w, _ = a.shape

    candidate = np.abs(a - np.array([133, 133, 133])).max(axis=2) <= 14

    visited = np.zeros((h, w), bool)
    q = deque()
    for x in range(w):
        for y in (0, h - 1):
            if candidate[y, x] and not visited[y, x]:
                visited[y, x] = True
                q.append((y, x))
    for y in range(h):
        for x in (0, w - 1):
            if candidate[y, x] and not visited[y, x]:
                visited[y, x] = True
                q.append((y, x))
    while q:
        y, x = q.popleft()
        for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            ny, nx = y + dy, x + dx
            if 0 <= ny < h and 0 <= nx < w and candidate[ny, nx] and not visited[ny, nx]:
                visited[ny, nx] = True
                q.append((ny, nx))

    fg = ~visited
    lab = np.zeros((h, w), np.int32)
    n = 0
    for y in range(h):
        for x in range(w):
            if fg[y, x] and lab[y, x] == 0:
                n += 1
                lab[y, x] = n
                q = deque([(y, x)])
                while q:
                    cy, cx = q.popleft()
                    for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        ny, nx = cy + dy, cx + dx
                        if 0 <= ny < h and 0 <= nx < w and fg[ny, nx] and lab[ny, nx] == 0:
                            lab[ny, nx] = n
                            q.append((ny, nx))
    keep = 1 + int(np.argmax([(lab == i).sum() for i in range(1, n + 1)]))

    alpha = np.where(lab == keep, 255, 0).astype(np.uint8)
    out = Image.fromarray(np.dstack([np.array(im), alpha]).astype(np.uint8), "RGBA")
    out.putalpha(out.split()[3].filter(ImageFilter.GaussianBlur(0.6)))
    return out.crop(out.split()[3].getbbox())


def make_sleeping(subject: Image.Image) -> Image.Image:
    """Cierra los ojos: rellena de piel solo los pixeles oscuros del ojo y
    dibuja el parpado. No rellena el rectangulo entero, para no aplanar
    el sombreado de la cara."""
    arr = np.array(subject)
    lum = arr[:, :, :3].astype(int).mean(axis=2)

    for (x0, y0, x1, y1) in EYE_BOXES:
        for y in range(y0, y1):
            for x in range(x0, x1):
                if lum[y, x] < 110 and arr[y, x, 3] > 200:
                    arr[y, x, :3] = SKIN

    out = Image.fromarray(arr, "RGBA")
    d = ImageDraw.Draw(out)
    d.line([(44, 51), (51, 50)], fill=LID, width=2)
    d.line([(64, 50), (71, 49)], fill=LID, width=2)
    return out


def make_sword(subject: Image.Image) -> Image.Image:
    """Espada alzada a la derecha del busto."""
    out = subject.copy()
    d = ImageDraw.Draw(out)

    d.polygon([(92, 92), (103, 92), (108, 30), (104, 20), (98, 26)],
              fill=BLADE, outline=OUTLINE)
    d.line([(97, 88), (104, 34)], fill=BLADE_HI, width=3)
    d.line([(99, 88), (101, 34)], fill=(196, 206, 220, 255), width=2)
    d.rectangle([85, 90, 111, 98], fill=GUARD, outline=OUTLINE)
    d.rectangle([95, 98, 104, 112], fill=GRIP, outline=OUTLINE)
    d.rectangle([102, 14, 107, 19], fill=BLADE_HI)
    d.rectangle([104, 12, 106, 14], fill=BLADE_HI)
    return out


def to_canvas(img: Image.Image) -> Image.Image:
    w = max(1, round(img.width * ART_H / img.height))
    small = img.resize((w, ART_H), Image.LANCZOS)
    small = small.filter(ImageFilter.UnsharpMask(radius=1.0, percent=120, threshold=2))

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    canvas.paste(small, ((CANVAS - w) // 2, (CANVAS - ART_H) // 2), small)
    return canvas


def draw_z(d: ImageDraw.ImageDraw, x: int, y: int, size: int) -> None:
    """Una 'z' de trazo de 1 px, cuyos tres trazos caben en size x size."""
    d.line([(x, y), (x + size - 1, y)], fill=Z_COLOR)
    d.line([(x + size - 1, y), (x, y + size - 1)], fill=Z_COLOR)
    d.line([(x, y + size - 1), (x + size - 1, y + size - 1)], fill=Z_COLOR)


def main() -> None:
    subject = extract_subject()

    idle = to_canvas(make_sleeping(subject))
    d = ImageDraw.Draw(idle)
    draw_z(d, 34, 1, 6)     # z grande
    draw_z(d, 41, 9, 4)     # z pequena

    sword = to_canvas(make_sword(subject))

    for name, img in (("link-idle.png", idle), ("link-sword.png", sword)):
        img.save(name, dpi=DPI)
        big = img.resize((CANVAS * 8, CANVAS * 8), Image.NEAREST)
        bg = Image.new("RGB", big.size, (0, 0, 0))
        bg.paste(big, (0, 0), big)
        bg.save("preview-" + name)
    print("listo: link-idle.png, link-sword.png")


if __name__ == "__main__":
    main()
