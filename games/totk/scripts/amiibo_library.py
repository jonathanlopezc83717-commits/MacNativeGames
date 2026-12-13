#!/usr/bin/env python3
"""Build the amiibo browser's catalog and thumbnails from the player's .bin dumps.

The browser (runtime/frontend.m, key 8) reads:

  assets/amiibo/catalog.json     name and series for each 8-byte amiibo id
  assets/amiibo/rewards.json     curated BotW/TotK rewards (written by hand, not here)
  assets/amiibo/thumbs/<id>.png  the physical figure, one small picture per id

The catalog and the pictures are generated from the dumps that exist right now in the
library folder, so the menu only offers what is actually on disk. Run this again after
adding or removing dumps:

  python3 games/totk/scripts/amiibo_library.py

Names and figure pictures come from the AmiiboAPI project
(https://github.com/N3evin/AmiiboAPI, database/amiibo.json and images/icon_*.png).
The pictures are downloaded once, reduced to card size and kept in thumbs/, which is
ignored by git: they are Nintendo's artwork, not part of this repository.

A dump's id is the eight bytes at 0x54..0x5B, printed as 0x + 16 hex digits. The four
files whose id differs from the official figure (ZELDA.bin, GANONDORF.bin, Pyra and
Mythra in the 2026-06 library) are mapped by their official id for display, and the
browser logs that their dump id does not match.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
ASSETS = ROOT / 'games' / 'totk' / 'assets' / 'amiibo'
DEFAULT_LIBRARY = Path('/Volumes/SSD JONA/Juegos/amiibos/amiiboall0630-1')
API_URL = 'https://raw.githubusercontent.com/N3evin/AmiiboAPI/master/database/amiibo.json'
IMAGE_URL = 'https://raw.githubusercontent.com/N3evin/AmiiboAPI/master/images/icon_{head}-{tail}.png'
CACHE = ASSETS / '.cache' / 'amiibo-api.json'
CARD = (240, 289)          # 2x a 120x145 card, 1.3x the 180x216 detail picture
USER_AGENT = 'MacNativeGames-amiibo-catalog/1'

# The library's four dumps whose id does not name the figure in the file name. The
# official id is what the game expects; displaying the right figure (with a warning)
# is more useful than an "unknown amiibo" card.
ID_ALIASES = {
    '0x0100000004190902': ('0x0101000004190902', 'Zelda - Tears of the Kingdom'),
    '0x01000000041a0902': ('0x01020100041a0902', 'Ganondorf - Tears of the Kingdom'),
    '0x2241000000000002': ('0x22410000041e0002', 'Pyra'),
    '0x2242000000000002': ('0x22420000041f0002', 'Mythra'),
}
# Picture overrides for the aliases above (the API request uses the official id, but the
# picture file names were published before these figures existed under that id).
IMAGE_ALIASES = {
    '0x0100000004190902': ('01010000', '04190902'),
    '0x01000000041a0902': ('01020100', '041a0902'),
    '0x2241000000000002': ('22410000', '041e0002'),
    '0x2242000000000002': ('22420000', '041f0002'),
}


def scan_library(root: Path) -> list[dict]:
    """Every NTAG215 dump under root, with its id and the bytes the game validates."""
    rows = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if not d.startswith('.'))
        for name in sorted(filenames):
            if name.startswith('._') or not name.lower().endswith('.bin'):
                continue
            path = Path(dirpath) / name
            try:
                data = path.read_bytes()
            except OSError as error:
                print(f'skip {path}: {error}', file=sys.stderr)
                continue
            valid = (532 <= len(data) <= 572 and len(data) >= 0x5C and
                     data[0x5B] == 0x02 and
                     data[3] == 0x88 ^ data[0] ^ data[1] ^ data[2] and
                     data[8] == data[4] ^ data[5] ^ data[6] ^ data[7])
            amiibo_id = '0x' + data[0x54:0x5C].hex() if len(data) >= 0x5C else ''
            relative = path.relative_to(root).as_posix()
            folder = relative.split('/', 1)[0] if '/' in relative else ''
            if folder.startswith('The Legend of Zelda'):
                series = 'The Legend of Zelda'
            elif folder == 'Super Smash Bros':
                series = 'Super Smash Bros.'
            else:
                series = folder or 'Amiibo'
            rows.append({'path': path, 'relative': relative, 'id': amiibo_id,
                         'series': series, 'valid': valid, 'size': len(data)})
    return rows


def fetch(url: str, timeout: int = 60) -> bytes:
    request = urllib.request.Request(url, headers={'User-Agent': USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read()


def load_api(force: bool) -> dict:
    CACHE.parent.mkdir(parents=True, exist_ok=True)
    if force or not CACHE.is_file():
        print(f'downloading {API_URL}')
        CACHE.write_bytes(fetch(API_URL))
    return json.loads(CACHE.read_text(encoding='utf-8'))


def official_id(amiibo_id: str) -> str:
    return ID_ALIASES.get(amiibo_id, (amiibo_id, ''))[0]


def catalog(rows: list[dict], api: dict, library: Path) -> dict:
    amiibos = api.get('amiibos', {})
    entries = {}
    for row in rows:
        amiibo_id = row['id']
        if not amiibo_id or amiibo_id in entries:
            continue
        name = amiibos.get(official_id(amiibo_id), {}).get('name') or ID_ALIASES.get(amiibo_id, ('', ''))[1]
        if not name:
            # Fall back to the dump's file name, dropping the "[XXX] 01 - " prefix.
            name = re.sub(r'^\s*\[[^\]]*\]\s*(?:\d+\s*[-–]\s*)?', '', Path(row['relative']).stem).strip()
        entry = {'name': name or 'Unknown amiibo', 'series': row['series']}
        oid = official_id(amiibo_id)
        if oid != amiibo_id:
            # The file's id is not the figure's official id: show the figure and its
            # rewards, but let the browser warn that the game may not read it as one.
            entry['official'] = oid
        entries[amiibo_id] = entry
    return {
        'version': 1,
        'generated': time.strftime('%Y-%m-%d'),
        'library': str(library),
        'source': 'AmiiboAPI (names, series and figure pictures)',
        'count': len(entries),
        'amiibos': dict(sorted(entries.items())),
    }


def image_names(amiibo_id: str) -> tuple[str, str]:
    if amiibo_id in IMAGE_ALIASES:
        return IMAGE_ALIASES[amiibo_id]
    return amiibo_id[2:10], amiibo_id[10:18]


def thumbnail(amiibo_id: str, path: Path, force: bool) -> str:
    if path.is_file() and not force:
        return 'kept'
    head, tail = image_names(amiibo_id)
    try:
        raw = fetch(IMAGE_URL.format(head=head, tail=tail))
    except (urllib.error.URLError, urllib.error.HTTPError) as error:
        return f'no picture ({error})'
    try:
        from PIL import Image
        import io
        image = Image.open(io.BytesIO(raw)).convert('RGBA')
        image.thumbnail(CARD, Image.LANCZOS)
        # A palette keeps every card around 20 KB; ZLIB's own optimizer handles the rest.
        image = image.quantize(colors=256, method=Image.FASTOCTREE)
        path.parent.mkdir(parents=True, exist_ok=True)
        image.save(path, 'PNG', optimize=True)
    except ImportError:
        return 'Pillow is not installed (python3 -m pip install pillow)'
    except OSError as error:
        return f'bad picture ({error})'
    return 'saved' if path.is_file() else 'not saved'


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--library', type=Path, default=Path(os.environ.get('TOTK_AMIIBO_LIBRARY', DEFAULT_LIBRARY)))
    parser.add_argument('--assets', type=Path, default=ASSETS)
    parser.add_argument('--no-thumbs', action='store_true', help='only write catalog.json')
    parser.add_argument('--force-thumbs', action='store_true', help='download pictures that already exist')
    parser.add_argument('--jobs', type=int, default=8)
    args = parser.parse_args()

    if not args.library.is_dir():
        print(f'library not found: {args.library}', file=sys.stderr)
        return 1
    rows = scan_library(args.library)
    valid = sum(1 for row in rows if row['valid'])
    print(f'{len(rows)} dumps in {args.library} ({valid} pass the NTAG215 checks)')
    entries = catalog(rows, load_api(force=False), args.library)
    args.assets.mkdir(parents=True, exist_ok=True)
    target = args.assets / 'catalog.json'
    target.write_text(json.dumps(entries, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    print(f'wrote {target} ({entries["count"]} amiibo)')
    if args.no_thumbs:
        return 0

    thumbs = args.assets / 'thumbs'
    tasks = [(amiibo_id, thumbs / f'{amiibo_id[2:]}.png') for amiibo_id in entries['amiibos']]
    counts = {}
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        futures = {pool.submit(thumbnail, amiibo_id, path, args.force_thumbs): amiibo_id for amiibo_id, path in tasks}
        for done, future in enumerate(concurrent.futures.as_completed(futures), 1):
            result = future.result()
            counts[result] = counts.get(result, 0) + 1
            if done % 100 == 0 or done == len(futures):
                print(f'  {done}/{len(futures)} pictures ({", ".join(f"{k}: {v}" for k, v in sorted(counts.items()))})')
    print(f'pictures in {thumbs}')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
