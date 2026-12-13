#!/usr/bin/env python3
"""Link chibi v2: sprite 24x24 dibujado a mano (exportado x2 = 48 px, 24 pt en el Touch Bar).

Estados:  sleep (sentado de frente, abrazado a la espada, zzz)
          walk  (frente, espada y escudo, suelas blancas alternadas)
          sword (camina con la espada alzada)
          run   (corre, espada alzada, enojado)

Uso:  python3 make_link_v2.py   (escribe en la carpeta del script)
"""
from PIL import Image

PAL = {
    '.': None,
    'K': (38, 26, 34),      # contorno
    'G': (132, 196, 88),    # gorro claro
    'g': (66, 118, 74),     # gorro oscuro
    'Y': (248, 232, 104),   # pelo
    'y': (226, 164, 52),    # pelo sombra
    'S': (242, 206, 168),   # piel
    's': (212, 160, 112),   # piel sombra
    'W': (255, 255, 255),   # brillo ojo
    'E': (52, 40, 72),      # ojo
    'T': (86, 140, 84),     # tunica
    't': (60, 98, 64),      # tunica sombra
    'B': (110, 72, 44),     # cinturon
    'b': (244, 210, 92),    # hebilla
    'L': (206, 210, 232),   # borde escudo
    'N': (42, 26, 186),     # escudo azul
    'R': (150, 34, 60),     # emblema rojo
    'V': (214, 222, 238),   # hoja
    'H': (255, 255, 255),   # filo
    'U': (232, 176, 52),    # guarda
    'P': (120, 78, 48),     # mango
    'M': (96, 62, 46),      # botas
    'O': (250, 250, 250),   # suelas
    'm': (232, 222, 200),   # pantalon claro
    'Z': (226, 238, 255),   # zzz
    'A': (230, 60, 60),     # enojo
}


def grid(rows):
    return [list(r) for r in rows]


def blank(w=24, h=24):
    return [['.'] * w for _ in range(h)]


def stamp(canvas, part, ox, oy):
    for y, row in enumerate(part):
        for x, c in enumerate(row):
            if c == '.':
                continue
            cy, cx = oy + y, ox + x
            if 0 <= cy < len(canvas) and 0 <= cx < len(canvas[0]):
                canvas[cy][cx] = c
    return canvas


def to_image(canvas, scale=1):
    h, w = len(canvas), len(canvas[0])
    im = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    px = im.load()
    for y in range(h):
        for x in range(w):
            c = PAL[canvas[y][x]]
            if c:
                px[x, y] = c + (255,)
    if scale != 1:
        im = im.resize((w * scale, h * scale), Image.NEAREST)
    return im


def outline(part, ch='K'):
    """Agrega contorno de 1px (4-vecinos) alrededor de los pixeles opacos."""
    h, w = len(part), len(part[0])
    out = [['.'] * (w + 2) for _ in range(h + 2)]
    for y in range(h):
        for x in range(w):
            out[y + 1][x + 1] = part[y][x]
    for y in range(h + 2):
        for x in range(w + 2):
            if out[y][x] != '.':
                continue
            for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                ny, nx = y + dy, x + dx
                if 1 <= ny <= h and 1 <= nx <= w and part[ny - 1][nx - 1] not in '.':
                    out[y][x] = ch
                    break
    return out


def P(*rows):
    w = max(len(r) for r in rows)
    return [list(r.ljust(w, '.')) for r in rows]


HEAD = P(
    "......GGGGGGG.......",
    "...GGGGGGGGGGGgg....",
    "...GGGGGGGGGGGgggg..",
    "...GGYYYYYYYYYYgggg.",
    "...YYYYYYYYYYYYYygg.",
    "..yyYYyYYYYYyYYyyy..",
    "SSKyySySSSSSySyyKSS.",
    ".SSKySWESSSSWEyKSS..",
    "..KyySEESSSSEEyyK...",
    "...yysSSSSSSSsyy....",
    ".....ssSSSSSss......",
)

BODY = P(
    ".TTTTTTTT.",
    "TTTTTTTTTT",
    "BBBBBbBBBB",
    "TTTTTTTTTT",
    ".tTTTTTTt.",
)

LEGS_STAND = P("mm..mm", "mm..mm", "MM..MM", "MM..MM")
LEGS_UP = P("mm..mm", "mm..mm", "mm..mm", "MM..MM", "MM..MM")
LEGS_A = P("mm..mm", "MM..mm", "OO..MM", "....MM")   # pie izq. levantado: suela blanca
LEGS_B = P("mm..mm", "mm..MM", "MM..OO", "MM....")   # pie der. levantado

SHIELD = P(
    "LLLLLL",
    "LNNNNL",
    "LNRRNL",
    "LNRRNL",
    "LNNNNL",
    ".LNNL.",
    "..LL..",
)

SWORD_DOWN = P(
    ".SS.",
    ".SS.",
    "UUUU",
    ".VH.",
    ".VH.",
    ".VH.",
    "..H.",
)

SWORD_UP = P(
    "...H.",
    "..VH.",
    "..VH.",
    "..VH.",
    "..VH.",
    "..VH.",
    "..VH.",
    "..VH.",
    ".UUUU",
    "..PP.",
    "..SS.",
    "..SS.",
    ".TT..",
    "TT...",
)

# ---------- perfil (dormido) ----------
HEAD_SIDE = P(
    ".....GGGGGG....",
    "...GGGGGGGGGG..",
    "..gGGGGGGGGGGG.",
    ".ggGGGGYYYYYYY.",
    ".gg.yYYYYYYYYYY",
    "gg..yyySSSSSyYS",
    "g.SSyySSSSSSSSS",
    "...SSySSSSSKKSs",
    "....ysSSSSSSSSS",
    ".....sSSSSSSSs.",
    "......ssSSSs...",
)

BODY_SIDE = P(
    "TTTTTTTTTTTTTTTSS",
    "TTTTTTT..mmm...SS",
    "BBBbBBB.mmmmm....",
    "TTTTTTTmmmm.MM...",
    "tTTTTTmmm...MM...",
    "tttttt.....MMMM..",
)

SWORD_PLANT = P(
    ".U.",
    ".P.",
    ".P.",
    ".P.",
    ".P.",
    ".P.",
    "UUU",
    ".V.",
    ".V.",
    ".V.",
    ".V.",
    ".H.",
)

Z_BIG = P("ZZZZZ", "....Z", "...Z.", "..Z..", ".Z...", "ZZZZZ")
Z_SMALL = P("ZZZ", "..Z", ".Z.", "Z..", "ZZZ")


def head_angry():
    h = [r[:] for r in HEAD]
    # cejas inclinadas: alto por fuera, bajo hacia el centro
    h[6][5] = 'K'; h[7][6] = 'K'; h[7][7] = 'K'
    h[6][14] = 'K'; h[7][12] = 'K'; h[7][13] = 'K'
    # ojos entrecerrados
    h[8][6] = 'E'; h[8][7] = 'E'; h[8][12] = 'E'; h[8][13] = 'E'
    # boca fruncida
    h[9][9] = 'K'; h[9][10] = 'K'; h[10][8] = 'K'; h[10][11] = 'K'
    return h


ANGER = P("A.A", ".A.", "A.A")
DUST = P(".L.", "LLL")
RUN_A = P("MM..mm", "OO..mm", "....MM", "....MM")
RUN_B = P("mm..MM", "mm..OO", "MM....", "MM....")


def front(legs, bob=0, sword='down', head=None, extras=()):
    c = blank()
    stamp(c, outline(legs), 8, 22 - len(legs))
    stamp(c, outline(BODY), 6, 12 + bob)
    stamp(c, outline(head or HEAD), 1, 0 + bob)
    if sword == 'down':
        stamp(c, outline(SWORD_DOWN), 15, 13 + bob)
    else:
        stamp(c, outline(SWORD_UP), 15, -1 + bob)
    stamp(c, outline(SHIELD), 1, 12 + bob)
    for part, x, y in extras:
        stamp(c, part, x, y)
    return c

def head_sleep():
    """Cabeza de frente con ojos cerrados y boquita."""
    h = [r[:] for r in HEAD]
    for x in (6, 7, 12, 13):
        h[7][x] = 'S'
        h[8][x] = 'K'
    h[8][5] = 's'; h[8][14] = 's'
    h[9][10] = 'K'
    return h


CROSS = P(".mmmmmmmmmmmm.", "mmmmMMMMMMmmmm", ".MMOOO..OOOMM.")   # piernas cruzadas
BODY_SIT = P(".TTTTTTTT.", "TTTTTTTTTT", "TBBBBbBBBT", ".tTTTTTTt.")
SWORD_LEAN = P(".U.", ".P.", ".P.", "UUU", ".VH", ".VH", ".VH", ".VH", ".VH", "..H")
ARM_LEAN = P("TT.", "TSS", ".SS")


def sleep(bob=0, z=0):
    """Sentado de frente, piernas cruzadas, abrazado a la espada clavada a su
    derecha, cabeza ladeada hacia ella. bob = cabeceo al respirar."""
    c = blank()
    stamp(c, outline(CROSS), 4, 18)
    stamp(c, outline(BODY_SIT), 6, 14)
    stamp(c, outline(SWORD_LEAN), 18, 8)
    stamp(c, outline(head_sleep()), 0, 3 + bob)
    stamp(c, outline(ARM_LEAN), 15, 12)
    if z == 0:
        stamp(c, Z_SMALL, 13, 2); stamp(c, Z_BIG, 17, 0)
    else:
        stamp(c, Z_BIG, 12, 0); stamp(c, Z_SMALL, 18, 2)
    return c

ANG = head_angry()
STATES = {
    'sleep': ([sleep(0, 0), sleep(1, 0), sleep(1, 1), sleep(0, 1)], 400),
    'walk':  ([front(LEGS_A), front(LEGS_UP, -1), front(LEGS_B), front(LEGS_UP, -1)], 180),
    'sword': ([front(LEGS_A, 0, 'up'), front(LEGS_UP, -1, 'up'), front(LEGS_B, 0, 'up'), front(LEGS_UP, -1, 'up')], 160),
    'run':   ([front(RUN_A, 0, 'up', ANG, [(ANGER, 0, 0), (DUST, 15, 21)]),
               front(LEGS_UP, -1, 'up', ANG, [(ANGER, 0, 1)]),
               front(RUN_B, 0, 'up', ANG, [(ANGER, 0, 0), (DUST, 6, 21)]),
               front(LEGS_UP, -1, 'up', ANG, [(ANGER, 0, 1)])], 90),
}


# ---------------- exportacion ----------------
import os

KEYS = [k for k in PAL if PAL[k]]


def to_p(canvas, scale=2):
    """Frame paletizado con indice 0 transparente (GIF limpio, sin halos)."""
    h, w = len(canvas), len(canvas[0])
    im = Image.new('P', (w, h), 0)
    flat = [0, 0, 0]
    for k in KEYS:
        flat += list(PAL[k])
    im.putpalette(flat + [0] * (768 - len(flat)))
    px = im.load()
    for y in range(h):
        for x in range(w):
            c = canvas[y][x]
            px[x, y] = 0 if c == '.' else KEYS.index(c) + 1
    return im.resize((w * scale, h * scale), Image.NEAREST)


def save_gif(path, frames, ms, scale=2):
    ims = [to_p(f, scale) for f in frames]
    ims[0].save(path, save_all=True, append_images=ims[1:], duration=ms,
                loop=0, transparency=0, disposal=2, optimize=False)


def main():
    out = os.path.dirname(os.path.abspath(__file__))
    base = front(LEGS_STAND)
    to_image(base, 2).save(os.path.join(out, 'link-base.png'), dpi=(144, 144))
    for name, (frames, ms) in STATES.items():
        save_gif(os.path.join(out, f'link-{name}.gif'), frames, ms)
        to_image(frames[0], 2).save(os.path.join(out, f'link-{name}.png'), dpi=(144, 144))

    # hoja de sprites (4 filas x 4 frames, 48 px cada uno, transparente)
    sheet = Image.new('RGBA', (48 * 4, 48 * len(STATES)), (0, 0, 0, 0))
    for j, (frames, _) in enumerate(STATES.values()):
        for i, f in enumerate(frames):
            sheet.alpha_composite(to_image(f, 2), (i * 48, j * 48))
    sheet.save(os.path.join(out, 'link-sheet.png'))

    # preview grande sobre negro: dormido -> camina -> espada -> corre -> dormido
    S = 8
    seq, durs = [], []
    for name, reps in (('sleep', 2), ('walk', 3), ('sword', 3), ('run', 5)):
        frames, ms = STATES[name]
        for _ in range(reps):
            for f in frames:
                bg = Image.new('RGBA', (24 * S + 32, 24 * S + 32), (0, 0, 0, 255))
                bg.alpha_composite(to_image(f, S), (16, 16))
                seq.append(bg.convert('RGB').quantize(64))
                durs.append(ms)
    seq[0].save(os.path.join(out, 'preview-animacion.gif'), save_all=True,
                append_images=seq[1:], duration=durs, loop=0)
    print('listo en', out)


if __name__ == '__main__':
    main()
