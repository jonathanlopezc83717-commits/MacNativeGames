#!/usr/bin/env python3
"""
Genera los tres estados del icono del item "cpu" a partir de UNA sola pose.

  link-idle.png   <- tu imagen tal cual          (uso <= 30 %)
  link-run.png    <- espejada + lineas de velocidad   (30 % < uso <= 70 %)
  link-sword.png  <- brillo alto + filo encendido     (uso > 70 %)

Salen con alfa (RGBA): el estado >70 % pinta fondo amarillo y un PNG opaco
dejaria un cuadro negro encima.

Aviso: son variantes por efecto sobre la misma pose, no poses nuevas. Si
consigues los frames reales, basta con sobrescribir link-run.png y
link-sword.png: el binario parcheado los lee en caliente, sin recompilar.

Uso:  python3 make_states.py
"""

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter

SRC = "src_link.webp"
SIZE = 48
DPI = (144, 144)


def base_sprite() -> Image.Image:
    """Sprite recortado y escalado a 48 px de alto, sobre negro."""
    img = Image.open(SRC).convert("RGB")
    a = np.array(img).max(axis=2)
    ys, xs = np.where(a > 40)
    img = img.crop((xs.min(), ys.min(), xs.max() + 1, ys.max() + 1))

    w = max(1, round(img.width * SIZE / img.height))
    small = img.resize((w, SIZE), Image.LANCZOS)
    small = small.filter(ImageFilter.UnsharpMask(radius=1.0, percent=140, threshold=2))

    canvas = Image.new("RGB", (SIZE, SIZE), (0, 0, 0))
    canvas.paste(small, ((SIZE - w) // 2, 0))
    return canvas


def make_run(sprite: Image.Image) -> Image.Image:
    """Espejado (se lee como otra pose) + lineas de velocidad a la izquierda."""
    out = sprite.transpose(Image.FLIP_LEFT_RIGHT)
    d = ImageDraw.Draw(out)
    for y, length, shade in ((14, 7, 210), (22, 10, 255), (31, 6, 180), (38, 4, 140)):
        d.rectangle([0, y, length, y], fill=(shade, shade, min(255, shade + 20)))
    return out


def make_sword(sprite: Image.Image) -> Image.Image:
    """Brillo alto + filo encendido + chispa. Sin difuminado: sobre amarillo
    un glow gaussiano deja un halo sucio."""
    out = ImageEnhance.Brightness(sprite).enhance(1.30)
    out = ImageEnhance.Color(out).enhance(1.25)
    d = ImageDraw.Draw(out)
    d.line([(22, 33), (44, 40)], fill=(255, 250, 215), width=1)      # filo
    d.rectangle([45, 16, 47, 17], fill=(255, 238, 160))              # chispa
    d.rectangle([46, 19, 47, 20], fill=(255, 255, 235))
    return out


def add_alpha(img: Image.Image, lo: float = 5.0, span: float = 12.0) -> Image.Image:
    """Alfa por luminancia: el negro de fondo se vuelve transparente, el
    contorno oscuro del dibujo (mas claro que el fondo) se conserva."""
    a = np.array(img).astype(np.float32)
    lum = a.max(axis=2)
    alpha = np.clip((lum - lo) / span, 0, 1) * 255
    return Image.fromarray(np.dstack([a, alpha]).astype(np.uint8), "RGBA")


def main() -> None:
    sprite = base_sprite()
    states = {
        "link-idle.png": sprite,
        "link-run.png": make_run(sprite),
        "link-sword.png": make_sword(sprite),
    }
    for name, img in states.items():
        rgba = add_alpha(img)
        rgba.save(name, dpi=DPI)
        rgba.resize((SIZE * 8, SIZE * 8), Image.NEAREST).save("preview-" + name)
    print("listo:", ", ".join(states))


if __name__ == "__main__":
    main()
