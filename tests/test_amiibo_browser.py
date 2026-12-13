"""The amiibo browser's data files (games/totk/assets/amiibo) and, when present, the player's library.

The menu itself is AppKit code in runtime/frontend.m; these checks keep the JSON the menu
reads consistent with the ids in the dumps and with the two games' reward tables.
"""
from pathlib import Path
import json
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / 'games' / 'totk' / 'assets' / 'amiibo'
LIBRARY = Path('/Volumes/SSD JONA/Juegos/amiibos/amiiboall0630-1')
ID = re.compile(r'^0x[0-9a-f]{16}$')
# The figures whose rewards Polygon and the BotW guides describe. Some are not in the
# 2026-06 library (Zelda & Loftwing, the four TotK sages); the table still names them.
REWARD_FIGURES = {
    '0x0100000000040002', '0x01000000034b0902', '0x01000000034c0902', '0x01000000034d0902',
    '0x01000000034e0902', '0x01000000034f0902', '0x0100000003530902', '0x0100000003540902',
    '0x01000000037c0002', '0x0100000003990902', '0x0100000004180902', '0x0100010000160002',
    '0x0100010003500902', '0x01010000000e0002', '0x0101000003520902', '0x0101000003560902',
    '0x0101000004190902', '0x0101010000170002', '0x0101030004140902', '0x01020100001b0002',
    '0x01020100041a0902', '0x01030000024f0902', '0x0105000003580902', '0x0106000003590902',
    '0x01070000035a0902', '0x01080000035b0902', '0x0109000004a30902', '0x010a000004a40902',
    '0x010b000004a50902', '0x010c000004a60902', '0x0140000003550902', '0x01410000035c0902',
}


def load(name):
    return json.loads((ASSETS / name).read_text(encoding='utf-8'))


class AmiiboBrowserData(unittest.TestCase):
    def test_catalog(self):
        catalog = load('catalog.json')['amiibos']
        self.assertGreater(len(catalog), 0)
        for amiibo_id, entry in catalog.items():
            self.assertRegex(amiibo_id, ID)
            self.assertTrue(entry['name'].strip(), amiibo_id)
            self.assertTrue(entry['series'].strip(), amiibo_id)
            if 'official' in entry:
                self.assertRegex(entry['official'], ID)
                self.assertNotEqual(entry['official'], amiibo_id)

    def test_rewards(self):
        rewards = load('rewards.json')
        for game in ('botw', 'totk'):
            self.assertIn('default', rewards[game])
            self.assertIn('compatible', rewards[game]['default'])
            self.assertEqual(set(rewards[game]['entries']), REWARD_FIGURES, game)
        for amiibo_id, entry in rewards['botw']['entries'].items():
            self.assertRegex(amiibo_id, ID)
            for key in ('exclusive', 'drops'):
                self.assertIsInstance(entry.get(key, []), list, f'{amiibo_id} {key}')
                for value in entry.get(key, []):
                    self.assertTrue(value.strip(), f'{amiibo_id} {key}')
            if entry.get('compatible') is False:
                self.assertTrue(entry.get('note'), amiibo_id)
            else:
                self.assertIsNotNone(entry.get('exclusive'), amiibo_id)
        for amiibo_id, entry in rewards['totk']['entries'].items():
            self.assertRegex(amiibo_id, ID)
            self.assertTrue(entry.get('reward'), amiibo_id)
            self.assertTrue(entry.get('other'), amiibo_id)
            for key in ('reward', 'other'):
                for value in entry[key]:
                    self.assertTrue(value.strip(), f'{amiibo_id} {key}')

    def test_reward_ids_are_known_figures(self):
        """Every reward id is a real figure, and every alias points at one that has rewards."""
        catalog = load('catalog.json')['amiibos']
        rewards = load('rewards.json')
        for game in ('botw', 'totk'):
            for amiibo_id in rewards[game]['entries']:
                self.assertIn(amiibo_id, REWARD_FIGURES, f'{game} {amiibo_id}')
        for entry in catalog.values():
            official = entry.get('official')
            if official in REWARD_FIGURES:
                self.assertIn(official, rewards['totk']['entries'], official)

    def test_spanish_menu_covers_every_reward_term(self):
        rewards = load('rewards.json')
        terms = set(rewards.get('terms_es', {}))
        notes = set(rewards.get('notes_es', {}))
        used_terms, used_notes = set(), set()
        for game in ('botw', 'totk'):
            for entry in rewards[game]['entries'].values():
                for key in ('exclusive', 'drops', 'reward', 'other'):
                    used_terms.update(entry.get(key, []))
                if entry.get('note'):
                    used_notes.add(entry['note'])
        self.assertEqual(sorted(used_terms - terms), [])
        self.assertEqual(sorted(used_notes - notes), [])
        for term, translation in rewards['terms_es'].items():
            self.assertTrue(term.strip() and translation.strip(), term)
        for note, translation in rewards['notes_es'].items():
            self.assertTrue(note.strip() and translation.strip(), note)

    def test_pictures_cover_the_catalog(self):
        thumbs = ASSETS / 'thumbs'
        if not thumbs.is_dir():
            self.skipTest('thumbnails have not been generated on this machine')
        catalog = load('catalog.json')['amiibos']
        missing = [amiibo_id for amiibo_id in catalog if not (thumbs / f'{amiibo_id[2:]}.png').is_file()]
        self.assertEqual(missing, [])

    def test_library_dumps_have_metadata(self):
        if not LIBRARY.is_dir():
            self.skipTest('the player’s amiibo library is not mounted')
        catalog = load('catalog.json')['amiibos']
        unknown = []
        for path in LIBRARY.rglob('*.bin'):
            if path.name.startswith('._'):
                continue
            data = path.read_bytes()
            if len(data) < 0x5C:
                unknown.append((str(path), 'short'))
                continue
            amiibo_id = '0x' + data[0x54:0x5C].hex()
            if amiibo_id not in catalog:
                unknown.append((str(path), amiibo_id))
        self.assertEqual(unknown, [])


if __name__ == '__main__':
    unittest.main()
