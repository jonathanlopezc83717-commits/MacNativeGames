"""The production amiibo browser (runtime/frontend.m) on a synthetic one-dump library.

No game data, GPU work or the player's library is used: a 540-byte NTAG215 fixture with
the id of the Super Smash Bros. Link figure exercises the catalog lookup, the card grid,
the two games' reward text and the selection write.
"""
from pathlib import Path
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def ntag215(amiibo_id: bytes) -> bytes:
    data = bytearray(540)
    data[0:3] = bytes([0x04, 0x64, 0x5A])
    data[3] = 0x88 ^ data[0] ^ data[1] ^ data[2]
    data[4:8] = bytes([0x3B, 0xFF, 0x61, 0x80])
    data[8] = data[4] ^ data[5] ^ data[6] ^ data[7]
    data[0x54:0x5C] = amiibo_id
    data[0x5B] = 0x02
    return bytes(data)


@unittest.skipUnless(sys.platform == 'darwin', 'AppKit requires macOS')
class AmiiboBrowserUI(unittest.TestCase):
    def test_browser(self):
        compiler = shutil.which('clang')
        if not compiler:
            self.skipTest('clang is required')
        sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-version'], text=True)
        if int(sdk.split('.')[0]) < 26 or int(platform.mac_ver()[0].split('.')[0]) < 26:
            self.skipTest('the production frontend requires macOS 26 and its SDK')
        with tempfile.TemporaryDirectory() as directory:
            library = Path(directory) / 'library'
            library.mkdir()
            (library / 'link.bin').write_bytes(ntag215(bytes.fromhex('0100000000040002')))
            # A non-Zelda figure: BotW generic drop, not compatible with TotK, so the
            # TotK filter must leave it out.
            (library / 'mario.bin').write_bytes(ntag215(bytes.fromhex('0000000000000002')))
            executable = Path(directory) / 'amiibo-browser'
            build = subprocess.run([
                compiler, '-std=c11', '-fobjc-arc', '-Wall', '-Wextra', '-Werror',
                '-Wno-deprecated-declarations',
                '-I' + str(ROOT / 'games/totk/third_party/d2r_gfx/gfx/nvn/include'),
                '-Wl,-undefined,dynamic_lookup', '-Wl,-dead_strip',
                str(ROOT / 'tests/amiibo_browser_probe.m'),
                '-framework', 'Cocoa', '-framework', 'Metal', '-framework', 'MetalFX',
                '-framework', 'QuartzCore', '-framework', 'CoreVideo',
                '-framework', 'UniformTypeIdentifiers', '-o', str(executable),
            ], capture_output=True, text=True, timeout=120)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)
            env = os.environ.copy()
            env.pop('TOTK_AMIIBO_LANG', None)   # Spanish is the default
            env.update(TOTK_AMIIBO_ASSETS=str(ROOT / 'games/totk/assets/amiibo'),
                       TOTK_AMIIBO_LIBRARY=str(library), TOTK_UI_LANG='en')
            run = subprocess.run([str(executable), str(library)], env=env,
                                 capture_output=True, text=True, timeout=60)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
            self.assertIn('pass: amiibo browser', run.stdout)


if __name__ == '__main__':
    unittest.main()
