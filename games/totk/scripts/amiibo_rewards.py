#!/usr/bin/env python3
"""Write assets/amiibo/rewards.json: what each Zelda-series amiibo gives in BotW and TotK.

This is a hand-curated table, kept as a script so the two games' entries stay side by
side and so a missing id or an empty list is caught before it reaches the menu. The
browser only shows entries for amiibo that exist in the player's library; other ids
fall back to the generic rules below.

Sources: Polygon's Tears of the Kingdom amiibo list (chest and other rewards), IGN's and
Pocket Tactics' Breath of the Wild guides (armor, weapons and companions), and the
games' own behaviour for non-Zelda figures. The menu names the figure, its series and
its rewards; it is a guide, not a promise: drops are random and the games reroll them.
"""
from __future__ import annotations

import json
from pathlib import Path
from amiibo_terms_es import NOTES as NOTES_ES, TERMS as TERMS_ES

OUT = Path(__file__).resolve().parents[1] / 'assets' / 'amiibo' / 'rewards.json'

# Breath of the Wild: exclusive armor/weapons/companions, then the common chest and
# material drops. An id not listed here gets the generic supply drop.
BOTW = {
    '0x0100000000040002': {
        'exclusive': ['Epona', 'Cap of Twilight', 'Tunic of Twilight', 'Trousers of Twilight'],
        'drops': ["Knight's Broadsword", "Soldier's Broadsword", "Traveler's Sword",
                  "Knight's Shield", "Soldier's Shield", "Traveler's Shield", 'Arrows x5'],
        'note': 'Fruit and mushrooms also scatter around the chest.',
    },
    '0x01000000034b0902': {
        'exclusive': ['Cap of Time', 'Tunic of Time', 'Trousers of Time', "Biggoron's Sword"],
        'drops': ['Royal Claymore', "Knight's Claymore", "Soldier's Claymore", 'Arrows x5'],
        'note': 'Raw meat.',
    },
    '0x01000000034c0902': {
        'exclusive': ['Fierce Deity Mask', 'Fierce Deity Armor', 'Fierce Deity Boots', 'Fierce Deity Sword'],
        'drops': ["Knight's Broadsword", 'Arrows x5'],
        'note': 'Mushrooms.',
    },
    '0x01000000034d0902': {
        'exclusive': ['Epona', 'Cap of Twilight', 'Tunic of Twilight', 'Trousers of Twilight'],
        'drops': ["Knight's Broadsword", "Soldier's Shield", 'Arrows x5'],
        'note': 'Same rewards as the Super Smash Bros. Link figure.',
    },
    '0x01000000034e0902': {
        'exclusive': ['Cap of the Sky', 'Tunic of the Sky', 'Trousers of the Sky', 'Goddess Sword'],
        'drops': ["Knight's Broadsword", "Soldier's Broadsword", 'Arrows x5'],
        'note': 'Fruit and mushrooms.',
    },
    '0x01000000034f0902': {
        'exclusive': ['Cap of the Hero', 'Tunic of the Hero', 'Trousers of the Hero', 'Sword'],
        'drops': ["Knight's Broadsword", "Soldier's Broadsword", "Traveler's Sword",
                  "Knight's Shield", "Soldier's Shield", "Traveler's Shield", 'Arrows x5'],
        'note': 'Rupees and arrows.',
    },
    '0x0100000003530902': {
        'exclusive': [],
        'drops': ['Falcon Bow', 'Royal Bow', "Knight's Bow", "Soldier's Bow", "Traveler's Bow", 'Arrows x5'],
        'note': 'No exclusive armor. Fish and meat.',
    },
    '0x0100000003540902': {
        'exclusive': ["Traveler's Bridle", "Traveler's Saddle"],
        'drops': ['Moonlight Scimitar', 'Royal Broadsword', "Knight's Broadsword",
                  "Soldier's Broadsword", "Traveler's Sword", 'Arrows x5'],
        'note': 'Mushrooms.',
    },
    '0x01000000037c0002': {
        'exclusive': [],
        'drops': ["Soldier's Claymore", 'Royal Claymore', 'Arrows x5'],
        'note': 'No exclusive armor. Meat.',
    },
    '0x0100000003990902': {
        'exclusive': [],
        'drops': [],
        'note': 'Generic loot in Breath of the Wild; no exclusive item.',
    },
    '0x0100000004180902': {
        'exclusive': [],
        'drops': [],
        'note': 'Tears of the Kingdom figure: generic loot in Breath of the Wild.',
    },
    '0x0100010000160002': {
        'exclusive': ['Cap of the Wind', 'Tunic of the Wind', 'Trousers of the Wind', 'Sea-Breeze Boomerang'],
        'drops': ['Boomerang', "Knight's Broadsword", "Soldier's Broadsword", 'Arrows x5'],
        'note': 'Fish.',
    },
    '0x0100010003500902': {
        'exclusive': ['Cap of the Wind', 'Tunic of the Wind', 'Trousers of the Wind', 'Sea-Breeze Boomerang'],
        'drops': ['Boomerang', "Knight's Broadsword", "Soldier's Broadsword", 'Arrows x5'],
        'note': 'Fish.',
    },
    '0x01010000000e0002': {
        'exclusive': ['Twilight Bow'],
        'drops': ['Royal Bow', "Knight's Bow", "Soldier's Bow", "Traveler's Bow", 'Star Fragment', 'Gems'],
        'note': 'Plants and herbs.',
    },
    '0x0101000003520902': {
        'exclusive': ["Hero's Shield"],
        'drops': ['Royal Shield', "Knight's Shield", "Soldier's Shield", "Traveler's Shield", 'Star Fragment', 'Gems'],
        'note': 'Plants and herbs.',
    },
    '0x0101000003560902': {
        'exclusive': [],
        'drops': ['Royal Shield', "Knight's Shield", "Soldier's Shield", "Traveler's Shield", 'Star Fragment', 'Gems'],
        'note': 'No exclusive armor. Herbs and plants.',
    },
    '0x0101000004190902': {
        'exclusive': [],
        'drops': [],
        'note': 'Tears of the Kingdom figure: generic loot in Breath of the Wild.',
    },
    '0x0101010000170002': {
        'exclusive': ["Sheik's Mask"],
        'drops': ['Eightfold Blade', 'Edge of Duality', 'Eightfold Longblade', 'Serpentine Spear',
                  'Phrenic Bow', "Shield of the Mind's Eye", 'Arrows x5'],
        'note': 'Mushrooms.',
    },
    '0x01020100001b0002': {
        'exclusive': ['Sword of the Six Sages'],
        'drops': ['Golden Claymore', "Knight's Claymore", "Soldier's Claymore", "Traveler's Claymore",
                  'Star Fragment', 'Gems', 'Lynel Guts', 'Lizalfos Tail', 'Moblin Guts'],
        'note': 'Arrows, rupees and Bokoblin guts.',
    },
    '0x01020100041a0902': {
        'exclusive': [],
        'drops': [],
        'note': 'Tears of the Kingdom figure: generic loot in Breath of the Wild.',
    },
    '0x01030000024f0902': {
        'exclusive': ['Wolf Link companion'],
        'drops': ['Raw meat'],
        'note': 'Wolf Link fights alongside you; no chest.',
    },
    '0x0105000003580902': {
        'exclusive': ['Vah Rudania Divine Helm'],
        'drops': ['Stone Smasher', 'Diamond'],
        'note': 'Rock salt, flint and gems.',
    },
    '0x0106000003590902': {
        'exclusive': ['Vah Naboris Divine Helm'],
        'drops': ['Moonlight Scimitar', 'Radiant Shield', 'Diamond'],
        'note': 'Raw meat.',
    },
    '0x01070000035a0902': {
        'exclusive': ['Vah Ruta Divine Helm'],
        'drops': ['Silverscale Spear', 'Diamond'],
        'note': 'Fish.',
    },
    '0x01080000035b0902': {
        'exclusive': ['Vah Medoh Divine Helm'],
        'drops': ['Falcon Bow', 'Diamond'],
        'note': 'Fruit and arrows.',
    },
    '0x0140000003550902': {
        'exclusive': [],
        'drops': ['Guardian weapons up to ++', 'Guardian shields up to ++', 'Ancient Cores',
                  'Ancient Arrows', 'Rusty weapons'],
        'note': 'Ancient materials and gems.',
    },
    '0x01410000035c0902': {
        'exclusive': [],
        'drops': ['Boko weapons'],
        'note': 'Raw meat and Bokoblin guts.',
    },
    # Compatible in the figure's own game, but not in Breath of the Wild.
    '0x0101030004140902': {'exclusive': [], 'drops': [], 'compatible': False,
                           'note': 'Not compatible with Breath of the Wild.'},
    '0x0109000004a30902': {'exclusive': [], 'drops': [], 'compatible': False,
                           'note': 'Not compatible with Breath of the Wild.'},
    '0x010a000004a40902': {'exclusive': [], 'drops': [], 'compatible': False,
                           'note': 'Not compatible with Breath of the Wild.'},
    '0x010b000004a50902': {'exclusive': [], 'drops': [], 'compatible': False,
                           'note': 'Not compatible with Breath of the Wild.'},
    '0x010c000004a60902': {'exclusive': [], 'drops': [], 'compatible': False,
                           'note': 'Not compatible with Breath of the Wild.'},
}

# Tears of the Kingdom: the chest reward (fabric, armor, special weapons) and the other
# drops, as published by Polygon for each figure.
TOTK = {
    '0x0100000004180902': {
        'reward': ["Champion's Leathers Fabric", "Knight's Broadsword"],
        'other': ['Mushrooms'],
    },
    '0x01020100041a0902': {
        'reward': ['Gerudo-King Fabric', 'Royal Broadsword', 'Gloom Sword'],
        'other': ['Raw meat, guts, and bombs'],
    },
    '0x0109000004a30902': {
        'reward': ['Sage of Lightning Fabric', 'Gerudo Scimitar', 'Gerudo Shield'],
        'other': ['Raw meat'],
    },
    '0x010a000004a40902': {
        'reward': ['Sage of Water Fabric', 'Zora Spear'],
        'other': ['Fish'],
    },
    '0x010b000004a50902': {
        'reward': ['Sage of the Wind Fabric', 'Swallow Bow', 'Falcon Bow'],
        'other': ['Fruit, arrows'],
    },
    '0x010c000004a60902': {
        'reward': ['Sage of Fire Fabric', 'Cobble Crusher'],
        'other': ['Gemstones'],
    },
    '0x0101000004190902': {
        'reward': ['Princess Zelda Fabric', "Soldier's Broadsword"],
        'other': ['Gemstones, herbs, flowers, and vegetables'],
    },
    '0x01410000035c0902': {
        'reward': ['Bokoblin Fabric', 'Boko weapons'],
        'other': ['Bokoblin guts and meat'],
    },
    '0x0105000003580902': {
        'reward': ['Goron-Champion Fabric', 'Vah Rudania Divine Helm', 'Cobble Crusher'],
        'other': ['Minerals and gemstones'],
    },
    '0x0140000003550902': {
        'reward': ['Ancient-Sheikah Fabric', 'Rusty weapons', 'Ancient Blades'],
        'other': ['Iron boxes with arrows and other materials inside'],
    },
    '0x0100000003530902': {
        'reward': ['Tunic of Memories Fabric', 'Bows', 'Ancient Blades'],
        'other': ['Meat and fish'],
    },
    '0x0100000003540902': {
        'reward': ['Hylian-Hood Fabric', "Soldier's Broadsword"],
        'other': ['Mushrooms'],
    },
    '0x01070000035a0902': {
        'reward': ['Zora-Champion Fabric', 'Vah Ruta Divine Helm', 'Zora Spear'],
        'other': ['Fish'],
    },
    '0x01080000035b0902': {
        'reward': ['Rito-Champion Fabric', 'Vah Medoh Divine Helm', 'Falcon Bow', 'Swallow Bow'],
        'other': ['Arrows, herbs, and vegetation'],
    },
    '0x0106000003590902': {
        'reward': ['Gerudo-Champion Fabric', 'Vah Naboris Divine Helm', 'Gerudo Scimitar'],
        'other': ['Meat'],
    },
    '0x0101000003560902': {
        'reward': ['Hyrule-Princess Fabric', "Knight's Shield", "Soldier's Shield"],
        'other': ['Gemstones and herbs'],
    },
    '0x01020100001b0002': {
        'reward': ['Demon King Fabric', 'Dusk Claymore', 'Gerudo Claymore'],
        'other': ['Bokoblin guts, meat, gemstones'],
    },
    '0x0100000000040002': {
        'reward': ['Epona', 'Twilight Armor', 'Mirror of Twilight Fabric', "Knight's Broadsword",
                   "Soldier's Shield (once Epona is registered)"],
        'other': ['Arrows, fruit, and vegetation'],
    },
    '0x0101010000170002': {
        'reward': ['Sheik Fabric', "Sheik's Mask", 'Eightfold Blade', "Shield of the Mind's Eye", 'Phrenic Bow'],
        'other': ['Arrows and mushrooms'],
    },
    '0x0100010000160002': {
        'reward': ['King of Red Lions Fabric', 'Wind Armor', 'Sea Breeze Shield', 'Sea Breeze Boomerang',
                   'Boomerang', "Knight's Broadsword"],
        'other': ['Arrows and fish'],
    },
    '0x01000000037c0002': {
        'reward': ['Lon Lon Ranch Fabric', 'Time Armor', 'Biggoron Sword', "Soldier's Claymore"],
        'other': ['Arrows and meat'],
    },
    '0x01010000000e0002': {
        'reward': ['Princess of Twilight Fabric', 'Dusk Bow', "Soldier's Bow", "Knight's Bow"],
        'other': ['Gemstones and herbs'],
    },
    '0x01000000034f0902': {
        'reward': ['Pixel Fabric', 'Hero Armor', 'Sword of the Hero', "Knight's Broadsword",
                   "Soldier's Shield", "Knight's Shield"],
        'other': ['Arrows and barrels with materials inside'],
    },
    '0x01000000034c0902': {
        'reward': ["Majora's Mask Fabric", 'Fierce Deity Armor', 'Fierce Deity Sword', "Knight's Broadsword"],
        'other': ['Mushrooms'],
    },
    '0x01000000034b0902': {
        'reward': ['Lon Lon Ranch Fabric', 'Time Armor', 'Biggoron Sword', "Soldier's Claymore"],
        'other': ['Arrows and meat'],
    },
    '0x0100010003500902': {
        'reward': ['King of Red Lions Fabric', 'Wind Armor', 'Sea Breeze Shield', 'Sea Breeze Boomerang',
                   'Boomerang', "Knight's Broadsword"],
        'other': ['Arrows and fish'],
    },
    '0x0101000003520902': {
        'reward': ['Bygone-Royal Fabric', 'Sea Breeze Shield', "Soldier's Shield", "Knight's Shield"],
        'other': ['Gemstones and herbs'],
    },
    '0x0100000003990902': {
        'reward': ['Egg Fabric', 'Awakening Armor', "Soldier's Broadsword"],
        'other': ['Arrows and barrels with materials inside'],
    },
    '0x01000000034e0902': {
        'reward': ['Sword-Spirit Fabric', 'Sky Armor', 'White Sword of the Sky', "Knight's Broadsword",
                   "Knight's Shield", "Soldier's Shield"],
        'other': ['Wooden boxes with materials inside'],
    },
    '0x01000000034d0902': {
        'reward': ['Epona', 'Twilight Armor', 'Mirror of Twilight Fabric', "Knight's Broadsword",
                   "Soldier's Shield (once Epona is registered)"],
        'other': ['Arrows, fruit, and vegetation'],
    },
    '0x01030000024f0902': {
        'reward': ['Mirror of Twilight Fabric'],
        'other': ['Meat'],
    },
    '0x0101030004140902': {
        'reward': ['Goddess Fabric', "Soldier's Bow", "Knight's Bow"],
        'other': ['Gemstones and herbs'],
    },
}


def sorted_entries(table: dict) -> dict:
    return dict(sorted(table.items()))


def main() -> int:
    ids = set(BOTW) | set(TOTK)
    for amiibo_id in sorted(ids):
        for game, table in (('botw', BOTW), ('totk', TOTK)):
            entry = table.get(amiibo_id)
            if entry is None:
                continue
            for key in ('exclusive', 'drops', 'reward', 'other'):
                for item in entry.get(key, []):
                    if not isinstance(item, str) or not item.strip():
                        raise SystemExit(f'{game} {amiibo_id}: empty {key} item')
    document = {
        'version': 1,
        'sources': {
            'totk': 'Polygon, "All Zelda: Tears of the Kingdom amiibo rewards and unlocks list"',
            'botw': 'Pocket Tactics and IGN Breath of the Wild amiibo guides',
        },
        'terms_es': dict(sorted(TERMS_ES.items())),
        'notes_es': dict(sorted(NOTES_ES.items())),
        'botw': {
            'default': {'compatible': True,
                        'note': 'Generic supply drop: 3-6 random ingredients scattered around you. No chest.'},
            'entries': sorted_entries(BOTW),
        },
        'totk': {
            'default': {'compatible': False,
                        'note': 'Not compatible with Tears of the Kingdom.'},
            'entries': sorted_entries(TOTK),
        },
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(document, indent=2, ensure_ascii=False) + '\n', encoding='utf-8')
    print(f'wrote {OUT} ({len(BOTW)} BotW entries, {len(TOTK)} TotK entries)')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
