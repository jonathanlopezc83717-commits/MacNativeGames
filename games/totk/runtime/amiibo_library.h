/* The amiibo library browser's data side, shared by the Mac menu (frontend.m, AppKit) and the iPad menu
   (ios/Sources/amiibo_ios.m, UIKit): the catalog and reward tables, the menu language, the library scan and the reward
   text as styled segments. Foundation only; each front end draws the segments with its own fonts and colours.
   Static functions in a header: both front ends are single translation units that include it once. */
#pragma once
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <string.h>
#include "game_version.h"
int setting_read(const char *name, char *word, size_t size, char *path, size_t path_size);   /* gamepad.m */
void setting_write(const char *name, const char *word, const char *what);
void runtime_amiibo_set_path(const char *);   /* applet_host.c: writes amiibo.txt */

static NSString *const TOTKAmiiboDefaultLibrary = @"/Volumes/SSD JONA/Juegos/amiibos/amiiboall0630-1";

static NSString *totk_amiibo_trim(NSString *text) {
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static NSDictionary *totk_amiibo_json(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    NSError *error = nil;
    id value = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
    if (![value isKindOfClass:NSDictionary.class]) {
        fprintf(stderr, "[totk] amiibo: %s is not a JSON object%s%s\n", path.UTF8String,
                error ? ": " : "", error ? error.localizedDescription.UTF8String : "");
        return nil;
    }
    return value;
}

/* amiibo/ inside the app (launcher's working folder), then the source tree for a run made
   by hand from games/totk. TOTK_AMIIBO_ASSETS still overrides both for a test. */
static NSString *totk_amiibo_assets(void) {
    const char *env = getenv("TOTK_AMIIBO_ASSETS");
    if (env && *env) return @(env);
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *candidate in @[@"amiibo", @"assets/amiibo", @"games/totk/assets/amiibo"]) {
        if ([fm fileExistsAtPath:[candidate stringByAppendingPathComponent:@"catalog.json"]]) return candidate;
    }
    return @"amiibo";
}

static NSDictionary *totk_amiibo_catalog(void) {
    static NSDictionary *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [totk_amiibo_assets() stringByAppendingPathComponent:@"catalog.json"];
        catalog = totk_amiibo_json(path) ?: @{@"amiibos": @{}};
        if (!catalog[@"amiibos"]) catalog = @{@"amiibos": @{}};
    });
    return catalog;
}

static NSDictionary *totk_amiibo_rewards(void) {
    static NSDictionary *rewards;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [totk_amiibo_assets() stringByAppendingPathComponent:@"rewards.json"];
        rewards = totk_amiibo_json(path) ?: @{@"botw": @{@"default": @{}, @"entries": @{}},
                                              @"totk": @{@"default": @{}, @"entries": @{}}};
    });
    return rewards;
}

/* Language of the amiibo browser alone (the rest of the host UI keeps TOTK_UI's English/Chinese):
   Spanish by default, English from the ES/EN control in the header, kept in amiibo-language.txt next to
   controls.txt. TOTK_AMIIBO_LANG=es|en overrides the saved choice, for tests and scripts. */
static NSString *totk_amiibo_language;

static NSString *totk_amiibo_language_code(void) {
    if (totk_amiibo_language) return totk_amiibo_language;
    const char *env = getenv("TOTK_AMIIBO_LANG");
    NSString *code = env && *env ? @(env) : nil;
    if (!code) {
        char word[64], setting[4096];
        if (setting_read("amiibo-language.txt", word, sizeof word, setting, sizeof setting)) code = totk_amiibo_trim(@(word));
    }
    totk_amiibo_language = [code.lowercaseString hasPrefix:@"en"] ? @"en" : @"es";
    return totk_amiibo_language;
}

static NSString *totk_amiibo_ui(NSString *spanish, NSString *english) {
    return [totk_amiibo_language_code() isEqualToString:@"en"] ? english : spanish;
}

static NSString *totk_amiibo_term(NSString *term) {
    if (![totk_amiibo_language_code() isEqualToString:@"es"]) return term;
    NSString *translated = [totk_amiibo_rewards() objectForKey:@"terms_es"][term];
    return translated.length ? translated : term;
}

static NSString *totk_amiibo_term_list(NSArray<NSString *> *terms) {
    NSMutableArray<NSString *> *localized = [NSMutableArray arrayWithCapacity:terms.count];
    for (NSString *term in terms) [localized addObject:totk_amiibo_term(term)];
    return [localized componentsJoinedByString:@" \u00b7 "];
}

static NSString *totk_amiibo_note(NSString *note) {
    if (![totk_amiibo_language_code() isEqualToString:@"es"]) return note;
    NSString *translated = [totk_amiibo_rewards() objectForKey:@"notes_es"][note];
    return translated.length ? translated : note;
}

static void totk_amiibo_set_language(NSString *code) {
    totk_amiibo_language = [code.lowercaseString hasPrefix:@"en"] ? @"en" : @"es";
    setting_write("amiibo-language.txt", totk_amiibo_language.UTF8String, "amiibo menu language");
}

static BOOL totk_amiibo_compatible(NSDictionary *game, NSString *official) {
    NSDictionary *entries = game[@"entries"] ?: @{};
    NSDictionary *fallback = game[@"default"] ?: @{};
    NSDictionary *entry = official.length ? entries[official] : nil;
    NSNumber *entryCompatible = entry[@"compatible"];
    return entry ? (entryCompatible ? entryCompatible.boolValue : YES) : [fallback[@"compatible"] boolValue];
}

static NSString *totk_amiibo_library(void) {
    const char *env = getenv("TOTK_AMIIBO_LIBRARY");
    if (env && *env) return @(env);
    char word[4096], setting[4096];
    if (setting_read("amiibo-library.txt", word, sizeof word, setting, sizeof setting)) {
        NSString *chosen = totk_amiibo_trim(@(word));
        if (chosen.length) return chosen;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:TOTKAmiiboDefaultLibrary]) return TOTKAmiiboDefaultLibrary;
    /* The older OneDrive copy named in the feature note still works for a library that
       has not moved to the SSD yet. */
    NSString *legacy = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/CloudStorage/OneDrive-Personal/GAMES/amiiboall0630-1"];
    if ([fm fileExistsAtPath:legacy]) return legacy;
    return TOTKAmiiboDefaultLibrary;
}

static NSString *totk_amiibo_current(void) {
    char word[4096], setting[4096];
    if (!setting_read("amiibo.txt", word, sizeof word, setting, sizeof setting)) return @"";
    return totk_amiibo_trim(@(word));
}

static NSString *totk_amiibo_fallback_name(NSString *file) {
    static NSRegularExpression *prefix;
    if (!prefix) prefix = [NSRegularExpression regularExpressionWithPattern:@"^\\[[^\\]]*\\]\\s*(?:[0-9]+\\s*[-–]\\s*)?"
                                                                   options:0 error:nil];
    NSString *stem = file.stringByDeletingPathExtension;
    if (prefix) stem = [prefix stringByReplacingMatchesInString:stem options:0 range:NSMakeRange(0, stem.length) withTemplate:@""];
    stem = totk_amiibo_trim(stem);
    return stem.length ? stem : file;
}

static NSString *totk_amiibo_series(NSString *relative) {
    NSArray<NSString *> *parts = [relative componentsSeparatedByString:@"/"];
    NSString *folder = parts.count > 1 ? parts.firstObject : @"";
    if ([folder hasPrefix:@"The Legend of Zelda"]) return @"The Legend of Zelda";
    if ([folder isEqualToString:@"Super Smash Bros"]) return @"Super Smash Bros.";
    return folder.length ? folder : @"Amiibo";
}

/* One pass over the library folder. A dump is valid when the game's own NTAG215 checks
   pass (the same ones nfp_load_dump applies); an invalid file is still listed so the menu
   can say why the rune will not see it. */
static NSArray<NSDictionary *> *totk_amiibo_scan(NSString *root) {
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    NSFileManager *fm = NSFileManager.defaultManager;
    BOOL directory = NO;
    if (![fm fileExistsAtPath:root isDirectory:&directory] || !directory) return items;
    NSDictionary *catalog = totk_amiibo_catalog()[@"amiibos"] ?: @{};
    NSDictionary *rewards = totk_amiibo_rewards();
    NSString *gameKey = !strcmp(GAME_FOLDER, "BotW") ? @"botw" : @"totk";
    NSDictionary *game = rewards[gameKey] ?: @{};
    NSDictionary *entries = game[@"entries"] ?: @{};
    NSDictionary *fallback = game[@"default"] ?: @{};
    NSString *active = totk_amiibo_current().stringByStandardizingPath;
    NSURL *rootURL = [NSURL fileURLWithPath:root isDirectory:YES];
    NSDirectoryEnumerator<NSURL *> *enumerator = [fm enumeratorAtURL:rootURL
                                          includingPropertiesForKeys:@[NSURLIsRegularFileKey, NSURLIsHiddenKey]
                                                             options:NSDirectoryEnumerationSkipsHiddenFiles
                                                        errorHandler:^BOOL(NSURL *url, NSError *error) {
        fprintf(stderr, "[totk] amiibo library: %s (%s)\n", error.localizedDescription.UTF8String, url.path.UTF8String);
        return YES;
    }];
    for (NSURL *url in enumerator) {
        if (![url.pathExtension.lowercaseString isEqualToString:@"bin"]) continue;
        if ([url.lastPathComponent hasPrefix:@"._"]) continue;
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:url.path options:NSDataReadingMappedIfSafe error:&error];
        if (!data) {
            fprintf(stderr, "[totk] amiibo library: cannot read %s: %s\n", url.path.UTF8String, error.localizedDescription.UTF8String);
            continue;
        }
        NSString *amiibo_id = @"";
        BOOL valid = NO;
        if (data.length >= 0x5C) {
            const unsigned char *b = data.bytes;
            NSMutableString *hex = [NSMutableString stringWithString:@"0x"];
            for (NSUInteger i = 0x54; i < 0x5C; i++) [hex appendFormat:@"%02x", b[i]];
            amiibo_id = hex;
            valid = data.length >= 532 && data.length <= 572 && b[0x5B] == 0x02 &&
                    b[3] == (unsigned char)(0x88 ^ b[0] ^ b[1] ^ b[2]) &&
                    b[8] == (unsigned char)(b[4] ^ b[5] ^ b[6] ^ b[7]);
        }
        NSString *relative = [url.path hasPrefix:root] ? [url.path substringFromIndex:root.length] : url.lastPathComponent;
        while ([relative hasPrefix:@"/"]) relative = [relative substringFromIndex:1];
        NSDictionary *meta = amiibo_id.length ? catalog[amiibo_id] : nil;
        NSString *name = meta[@"name"];
        if (!name.length) name = totk_amiibo_fallback_name(url.lastPathComponent);
        NSString *series = meta[@"series"];
        if (!series.length) series = totk_amiibo_series(relative);
        NSString *official = meta[@"official"] ?: (amiibo_id.length ? amiibo_id : @"");
        NSDictionary *entry = official.length ? entries[official] : nil;
        NSNumber *entryCompatible = entry[@"compatible"];
        BOOL compatible = entry ? (entryCompatible ? entryCompatible.boolValue : YES) : [fallback[@"compatible"] boolValue];
        BOOL compatibleBotW = totk_amiibo_compatible(rewards[@"botw"], official);
        BOOL compatibleTotK = totk_amiibo_compatible(rewards[@"totk"], official);
        NSInteger rank = !valid ? -1 : entry ? (compatible ? 2 : 0) : ([fallback[@"compatible"] boolValue] ? 1 : 0);
        BOOL isActive = active.length && [url.path.stringByStandardizingPath isEqualToString:active];
        [items addObject:@{
            @"id": amiibo_id,
            @"official": official,
            @"name": name,
            @"series": series,
            @"relative": relative,
            @"path": url.path,
            @"valid": @(valid),
            @"compatible": @(compatible),
            @"botw": @(compatibleBotW),
            @"totk": @(compatibleTotK),
            @"active": @(isActive),
            @"rank": @(rank),
            @"size": @(data.length),
        }];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult byRank = [b[@"rank"] compare:a[@"rank"]];
        if (byRank != NSOrderedSame) return byRank;
        BOOL za = [a[@"series"] isEqualToString:@"The Legend of Zelda"];
        BOOL zb = [b[@"series"] isEqualToString:@"The Legend of Zelda"];
        if (za != zb) return za ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult byName = [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
        if (byName != NSOrderedSame) return byName;
        return [a[@"relative"] localizedCaseInsensitiveCompare:b[@"relative"]];
    }];
    return items;
}
/* The reward text of one scanned item, as segments for a front end to draw: @[text, style, colour, space before].
   Styles: body, small, heading, label. Colours: white, gray, faint, botw, totk, warn. game_key: the running game. */
static NSArray<NSArray *> *totk_amiibo_reward_segments(NSDictionary *item, NSString *game_key) {
    NSMutableArray<NSArray *> *out = [NSMutableArray array];
    void (^add)(NSString *, NSString *, NSString *, CGFloat) = ^(NSString *text, NSString *style, NSString *color, CGFloat before) {
        [out addObject:@[text, style, color, @(out.count ? before : 0)]];
    };
    if (![item[@"valid"] boolValue])
        add(totk_amiibo_ui(@"Este archivo no es un dump NTAG215 válido; el juego no lo va a escanear.\n", @"This file is not a valid NTAG215 dump; the game will not scan it.\n"), @"small", @"warn", 0);
    NSString *official = item[@"official"];
    if (official.length && ![official isEqualToString:item[@"id"]])
        add([NSString stringWithFormat:totk_amiibo_ui(@"El ID del dump %@ no coincide con el de la figura oficial %@; el juego podría no leerlo como este amiibo.\n", @"Dump id %@ differs from the official figure %@; the game may not read it as this amiibo.\n"),
             item[@"id"], official], @"small", @"warn", 6);
    if ([item[@"active"] boolValue]) add(totk_amiibo_ui(@"Elegido para el próximo escaneo.\n", @"Selected for the next scan.\n"), @"small", @"botw", 6);
    NSDictionary *rewards = totk_amiibo_rewards();
    NSArray<NSString *> *order = [game_key isEqualToString:@"botw"] ? @[@"botw", @"totk"] : @[@"totk", @"botw"];
    for (NSString *key in order) {
        NSDictionary *game = rewards[key];
        if (![game isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *entry = game[@"entries"][official.length ? official : @""];
        NSDictionary *fallback = game[@"default"] ?: @{};
        NSNumber *entryCompatible = entry[@"compatible"];
        BOOL compatible = entry ? (entryCompatible ? entryCompatible.boolValue : YES) : [fallback[@"compatible"] boolValue];
        BOOL current = [key isEqualToString:game_key];
        BOOL botw = [key isEqualToString:@"botw"];
        NSString *title = botw ? @"Breath of the Wild" : @"Tears of the Kingdom";
        if (current) title = [title stringByAppendingString:totk_amiibo_ui(@"  ·  este juego", @"  ·  this game")];
        add([title stringByAppendingString:@"\n"], @"heading", current ? (botw ? @"botw" : @"totk") : @"faint", 14);
        NSString *fallbackNote = botw
            ? totk_amiibo_ui(@"Drop genérico de suministros: 3–6 ingredientes al azar. Sin cofre.",
                              @"Generic supply drop: 3-6 random ingredients scattered around you. No chest.")
            : totk_amiibo_ui(@"No es compatible con Tears of the Kingdom.", @"Not compatible with Tears of the Kingdom.");
        if (!compatible) {
            NSString *note = entry[@"note"] ? totk_amiibo_note(entry[@"note"]) : fallbackNote;
            add([note stringByAppendingString:@"\n"], @"body", @"gray", 4);
            continue;
        }
        if (!entry) { add([fallbackNote stringByAppendingString:@"\n"], @"body", @"gray", 4); continue; }
        if (botw) {
            NSArray *exclusive = entry[@"exclusive"];
            if (exclusive.count) {
                add(totk_amiibo_ui(@"Exclusivo\n", @"Exclusive\n"), @"label", @"gray", 8);
                for (NSString *name in exclusive) add([NSString stringWithFormat:@"• %@\n", totk_amiibo_term(name)], @"body", @"white", 1);
            } else add(totk_amiibo_ui(@"Sin objeto exclusivo\n", @"No exclusive item\n"), @"small", @"gray", 8);
            NSArray *drops = entry[@"drops"];
            if (drops.count) {
                add(totk_amiibo_ui(@"También suelta\n", @"Also drops\n"), @"label", @"gray", 8);
                add([totk_amiibo_term_list(drops) stringByAppendingString:@"\n"], @"body", @"white", 2);
            }
        } else {
            NSArray *reward = entry[@"reward"];
            if (reward.count) {
                add(totk_amiibo_ui(@"Recompensa del cofre\n", @"Chest reward\n"), @"label", @"gray", 8);
                for (NSString *name in reward) add([NSString stringWithFormat:@"• %@\n", totk_amiibo_term(name)], @"body", @"white", 1);
            }
            NSArray *other = entry[@"other"];
            if (other.count) {
                add(totk_amiibo_ui(@"Otros drops\n", @"Other drops\n"), @"label", @"gray", 8);
                add([totk_amiibo_term_list(other) stringByAppendingString:@"\n"], @"body", @"white", 2);
            }
        }
        if (entry[@"note"]) add([totk_amiibo_note(entry[@"note"]) stringByAppendingString:@"\n"], @"small", @"gray", 6);
    }
    add(totk_amiibo_ui(@"Los drops son aleatorios; cada figura se puede escanear una vez al día.\n", @"Drops are random; each figure can be scanned once a day.\n"), @"small", @"faint", 14);
    return out;
}

/* The game the menu runs in: the reward table's key and the sort's first figures. */
static NSString *totk_amiibo_game_key(void) { return !strcmp(GAME_FOLDER, "BotW") ? @"botw" : @"totk"; }
