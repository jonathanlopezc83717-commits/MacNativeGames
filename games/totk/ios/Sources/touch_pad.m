#import "touch_pad.h"
#import <GameController/GameController.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include "runtime.h"
#include "fps_overlay.h"   /* the HUD row: current mode and the live cycle */

/* Layout inside the safe area (clear of the iPhone's notch, rounded corners and home indicator), like a Switch
   controller: ZL/L and R/ZR along the top with − and + between them, and two columns mirroring each other: on the left
   the d-pad above the left stick, on the right A/B/X/Y above the camera stick. Each stick is drawn at its resting place
   until a finger takes it; the sticks sit a little toward the middle. L3 / R3 (stick press) are in the bottom corners,
   under ZL / ZR.
   A touch that misses every button is a stick, centred where the finger went down: the left stick on the left half,
   the camera (right stick) on the right half. Bits are the Npad buttons. While a game controller is connected the layer
   is hidden; a touch shows it and works as usual, and it hides again 3 seconds after the last finger lifts.
   A gear at the top centre opens a settings panel (enable, size, aspect, screen / internal resolution, HUD, button
   assignment, rearrange, reset); rearranging enters an edit mode whose per-button offsets are kept in NSUserDefaults,
   as are the enable flag, the size and the panel's own choices (W1: TOTKAspectFill, TOTKIOSDrawableH, TOTKRenderRes,
   TOTKHUDMode). Button assignment opens a subscreen that arms gamepad.m's capture (W2: runtime_gamepad_remap_*). */
typedef struct { CGPoint at; uint64_t bit; NSString *label; CGFloat size; } TouchButton;
/* Every rect, computed in one place and shared by drawRect: and the touch hit-test. */
typedef struct {
    CGRect gear;                 // settings gear, top centre, between − and +
    CGRect panel, rows[12];       // the settings panel and its rows (kPanelRows; 12 at most)
    CGRect sizeMinus, sizePlus;  // the Tamaño row's stepper
} TouchLayout;
enum { kButtonCount = 16 };
static const CGFloat kButtonSize = 46;
static const NSTimeInterval kHideAfter = 3;   // seconds after the last finger lifts, with a controller connected
static NSString *const kTouchEnabled = @"TOTKTouchEnabled", *kTouchScale = @"TOTKTouchScale",
                  *kTouchOffsets = @"TOTKTouchOffsets",
                  *kAspectFill = @"TOTKAspectFill",     // YES = fill the screen (main.m leaves TOTK_ASPECT unset)
                  *kDrawableH = @"TOTKIOSDrawableH",    // NSNumber: the drawable's height, 0 = native pixels
                  *kRenderRes = @"TOTKRenderRes",       // NSString "<w>x<h>"; the key is absent for Auto
                  *kHudMode = @"TOTKHUDMode",          // NSNumber: HUD_MODE_* (0 off, 1 all, 2 minimal)
                  *kIpadMotion = @"TOTK_IPAD_MOTION";   // NSNumber: gyro source, motion_ios.m (0 off, 1 iPad, 2 Joy-Con R, 3 L, 4 auto)

/* The settings panel's rows. The internal-render row is TOTK only: BotW's iOS scene size is fixed at build time
   (game_patches_botw.c patch_phone_render; TOTK_RENDER_RES has no usable range on iOS), so the row would do nothing. */
#ifdef GAME_BOTW
enum { kRowEnable, kRowSize, kRowAspect, kRowScreen, kRowHud, kRowMotion, kRowAmiibo, kRowAssign, kRowEdit, kRowReset, kRowClose, kPanelRows };
#else
enum { kRowEnable, kRowSize, kRowAspect, kRowScreen, kRowRender, kRowHud, kRowMotion, kRowAmiibo, kRowAssign, kRowEdit, kRowReset, kRowClose, kPanelRows };
#endif

static BOOL english_ui(void) { return [NSLocale.preferredLanguages.firstObject hasPrefix:@"en"]; }   // the same rule as main.m's zh check

/* The "Assign buttons" subscreen (W2): one row per Switch action (controller_switch_names order, the same 16 bits the
   pad shows) plus Volver; gamepad.m's capture callback lands on the main queue and refreshes the armed row. */
@interface TOTKTouchPad ()
- (void)openRemap;
- (void)closeRemap;
- (void)remapFired;
@end
static __weak TOTKTouchPad *remapPad;
static void remap_fired(int switchBit, int physicalIndex) { (void)switchBit; (void)physicalIndex; [remapPad remapFired]; }

static NSString *action_label(int i) {
    static NSString *const es[] = {@"A", @"B", @"X", @"Y", @"Stick L", @"Stick R", @"L", @"R", @"ZL", @"ZR",
                                   @"Más", @"Menos", @"Izq", @"Arriba", @"Der", @"Abajo"};
    static NSString *const en[] = {@"A", @"B", @"X", @"Y", @"Stick L", @"Stick R", @"L", @"R", @"ZL", @"ZR",
                                   @"Plus", @"Minus", @"Left", @"Up", @"Right", @"Down"};
    return (english_ui() ? en : es)[i];
}
/* The physical button driving this Switch action: "South", "L1"... (controller_physical_names, capitalised). */
static NSString *binding_label(int i) {
    int physical = runtime_gamepad_map_get(i);
    if (physical < 0) return @"—";
    const char *name = runtime_gamepad_physical_name(physical);
    if (!name || !*name) return @"—";
    NSString *s = [NSString stringWithUTF8String:name];
    return s.length ? [s stringByReplacingCharactersInRange:NSMakeRange(0, 1) withString:[s substringToIndex:1].uppercaseString] : @"—";
}

/* main.m / frontend_ios.m: rebuild the drawable from TOTK_IOS_DRAWABLE_H (the aspect follows in runtime_aspect_view). */
void runtime_ios_sync_drawable(UIView *host);
int motion_ios_set(int src);   /* motion_ios.m: the gyro source to persist (0 where the iPad has no device motion) */
int motion_ios_active(const char **name);
void amiibo_ios_present(int for_scan);   /* amiibo_ios.m: the amiibo menu over the game */   /* motion_ios.m: 0 nothing feeds, 1 the iPad, 2 a controller (*name) */

/* The value each cycling row shows, from the state itself (the runtime's, not a copy kept here). */
static NSString *aspect_label(void) {
    int step = runtime_aspect_step();   // runtime.h: -1 where the game has no aspect key (TOTK_ASPECT=0 / 16:9)
#ifdef GAME_BOTW
    /* BotW's toggle has two steps only: 16:9 (0) and the wide one (2) — on iOS the screen's shape, so full screen. */
    return step == 2 ? (english_ui() ? @"Full screen" : @"Pantalla completa") : @"16:9";
#else
    if (step == 1) return english_ui() ? @"Full screen" : @"Pantalla completa";
    return step == 2 ? @"21:9" : @"16:9";   // 0, or -1 where the launch kept 16:9
#endif
}
static NSString *drawable_label(void) {
    const char *e = getenv("TOTK_IOS_DRAWABLE_H");
    long h = e ? strtol(e, NULL, 10) : 720;   // 720: frontend_ios.m's default without the variable
    return h == 0 ? (english_ui() ? @"Native" : @"Nativa") : [NSString stringWithFormat:@"%ldp", h];
}
static NSString *hud_label(void) {
    switch (fps_overlay_hud_mode()) {
    case HUD_MODE_MINIMAL: return english_ui() ? @"Minimal" : @"Mínimo";
    case HUD_MODE_OFF: return english_ui() ? @"Hidden" : @"Oculto";
    default: return english_ui() ? @"All" : @"Todo";
    }
}
/* The Giroscopio row: the chosen source, and under it what feeds right now. */
static NSString *motion_label(void) {
    static NSString *const es[] = {@"No", @"iPad", @"Mando R", @"Mando L", @"Auto"};
    static NSString *const en[] = {@"Off", @"iPad", @"Controller R", @"Controller L", @"Auto"};
    NSInteger src = [NSUserDefaults.standardUserDefaults integerForKey:kIpadMotion];
    return (english_ui() ? en : es)[src >= 0 && src < 5 ? src : 0];
}
static NSString *motion_note(void) {
    if ([NSUserDefaults.standardUserDefaults integerForKey:kIpadMotion] == 0) return @"";
    const char *name = NULL;
    switch (motion_ios_active(&name)) {
    case 2: return [NSString stringWithFormat:english_ui() ? @"using %s" : @"usando %s", name ?: "?"];
    case 1: return english_ui() ? @"using iPad" : @"usando iPad";
    default: return english_ui() ? @"no controller with gyro" : @"sin mando con giroscopio";
    }
}
#ifndef GAME_BOTW
static NSString *render_label(void) {
    NSString *v = [NSUserDefaults.standardUserDefaults stringForKey:kRenderRes];
    return v.length ? [v stringByReplacingOccurrencesOfString:@"x" withString:@"×"] : @"Auto";
}
#endif

@implementation TOTKTouchPad {
    NSMapTable<UITouch *, NSValue *> *points;
    NSMapTable<UITouch *, NSValue *> *leftOrigins;    // where each left-stick touch went down
    NSMapTable<UITouch *, NSValue *> *rightOrigins;   // the same for the camera stick
    BOOL gamepad, concealed;                          // a controller is connected; the layer is hidden for it
    NSTimer *hideTimer;
    BOOL enabled, panelOpen, editing, assigning;   // touch controls on; settings panel; button-move mode; remap subscreen
    int armedBit;                                  // the remap row armed for capture (0..15), -1 none
    CGFloat scale;                                    // multiplies every size, 0.6–1.6
    NSMutableDictionary<NSString *, NSValue *> *offsets;   // bit as decimal string → delta from the base layout
    UITouch *dragTouch; uint64_t dragBit;             // the button being dragged in edit mode
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.multipleTouchEnabled = YES; self.backgroundColor = UIColor.clearColor; self.contentMode = UIViewContentModeRedraw;
        points = [NSMapTable strongToStrongObjectsMapTable];
        leftOrigins = [NSMapTable strongToStrongObjectsMapTable];
        rightOrigins = [NSMapTable strongToStrongObjectsMapTable];
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        enabled = [d objectForKey:kTouchEnabled] ? [d boolForKey:kTouchEnabled] : YES;
        scale = [d objectForKey:kTouchScale] ? [d floatForKey:kTouchScale] : 1.0;
        scale = MIN(1.6, MAX(0.6, scale));
        offsets = [NSMutableDictionary dictionary];
        NSDictionary *saved = [d dictionaryForKey:kTouchOffsets];
        for (NSString *bit in saved) {
            NSArray<NSString *> *xy = [saved[bit] componentsSeparatedByString:@","];
            if (xy.count == 2) offsets[bit] = [NSValue valueWithCGPoint:CGPointMake(xy[0].floatValue, xy[1].floatValue)];
        }
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(controllersChanged:) name:GCControllerDidConnectNotification object:nil];
        [center addObserver:self selector:@selector(controllersChanged:) name:GCControllerDidDisconnectNotification object:nil];
        [self controllersChanged:nil];
    }
    return self;
}

- (void)controllersChanged:(NSNotification *)note {
    BOOL connected = NO;
    if (panelOpen) dispatch_async(dispatch_get_main_queue(), ^{ [self setNeedsDisplay]; });   // the Giroscopio note, after motion_ios.m re-picks
    for (GCController *controller in GCController.controllers)
        if (controller.extendedGamepad && !([note.name isEqualToString:GCControllerDidDisconnectNotification] && controller == note.object)) connected = YES;
    if (connected == gamepad) return;
    gamepad = connected; [hideTimer invalidate]; hideTimer = nil;
    if (gamepad) [self conceal]; else { concealed = NO; [self setNeedsDisplay]; }
}

/* Forget held touches and send a neutral state: used when the layer conceals, the panel opens, edit mode starts or
   ends, and the controls are switched off — fingers down at that moment would otherwise hold their buttons and sticks. */
- (void)suppress {
    [points removeAllObjects]; [leftOrigins removeAllObjects]; [rightOrigins removeAllObjects]; dragTouch = nil;
    [self updateState];
}
- (void)conceal { concealed = YES; [self suppress]; }

- (void)hideLater {
    [hideTimer invalidate]; hideTimer = nil;
    if (!gamepad || points.count) return;
    __weak TOTKTouchPad *weakSelf = self;
    hideTimer = [NSTimer scheduledTimerWithTimeInterval:kHideAfter repeats:NO block:^(NSTimer *timer) {
        (void)timer; TOTKTouchPad *pad = weakSelf; if (pad) [pad concealIfIdle];
    }];
}
- (void)concealIfIdle { if (gamepad && !points.count) [self conceal]; }

- (CGRect)area { return UIEdgeInsetsInsetRect(self.bounds, self.safeAreaInsets); }
- (CGFloat)stickRadius { return MIN(70, self.area.size.height * .16) * scale; }
/* Distance between the centre of a button diamond (A/B/X/Y, the d-pad) and each of its buttons. */
- (CGFloat)diamond { return MIN(52, self.area.size.height * .14) * scale; }
- (CGFloat)hitRadius { return MIN(36, MIN(52, self.area.size.height * .14) * .68) * scale; }
/* How far the two columns sit inside the safe area: 14% of its width. On an iPhone they move halfway from there toward
   the screen edge, so the gap between the screen edge and the d-pad or A/B/X/Y is half as wide (the user's choice,
   2026-10-19; about 38 points on an iPhone 14, clear of the notch); the stick rings stay inside the safe area. */
- (CGFloat)columnInset {
    CGFloat full = self.area.size.width * .14;
    if (self.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return full;
    CGFloat side = MAX(self.safeAreaInsets.left, self.safeAreaInsets.right), edgeGap = side + full - (self.diamond + kButtonSize * scale / 2);
    return MAX(full - edgeGap / 2, self.stickRadius + 4);
}
/* The shoulder buttons move outward the same way on an iPhone: the gap between the screen edge and ZL / ZR is halved,
   and L / R move with them. */
- (CGFloat)shoulderShift {
    if (self.traitCollection.userInterfaceIdiom != UIUserInterfaceIdiomPhone) return 0;
    CGFloat side = MAX(self.safeAreaInsets.left, self.safeAreaInsets.right);
    return (side + self.area.size.width * .05 - kButtonSize * scale / 2) / 2;
}
- (CGPoint)restingStick:(BOOL)right {
    CGRect a = self.area; CGFloat inset = self.columnInset + self.stickRadius * 1.9;
    return CGPointMake(right ? CGRectGetMaxX(a) - inset : CGRectGetMinX(a) + inset, CGRectGetMinY(a) + a.size.height * .80);
}

/* The layout without the edit-mode offsets: what a drag measures against. */
- (void)baseButtons:(TouchButton *)b {
    CGRect a = self.area; CGFloat x = CGRectGetMinX(a), y = CGRectGetMinY(a), w = a.size.width, h = a.size.height, d = self.diamond;
    CGFloat top = y + h * .12, bottom = y + h * .88, sz = kButtonSize * scale;
    CGFloat inset = self.columnInset, shift = self.shoulderShift;
    CGPoint face = CGPointMake(x + w - inset, y + h * .42), pad = CGPointMake(x + inset, y + h * .42);
    TouchButton all[kButtonCount] = {
        {{face.x + d, face.y}, 1, @"A", sz}, {{face.x, face.y + d}, 2, @"B", sz}, {{face.x, face.y - d}, 4, @"X", sz}, {{face.x - d, face.y}, 8, @"Y", sz},
        {{x + w * .05 - shift, top}, 256, @"ZL", sz}, {{x + w * .16 - shift, top}, 64, @"L", sz}, {{x + w * .84 + shift, top}, 128, @"R", sz}, {{x + w * .95 + shift, top}, 512, @"ZR", sz},
        {{x + w * .40, top}, 2048, @"−", sz}, {{x + w * .60, top}, 1024, @"+", sz},
        {{pad.x - d, pad.y}, 4096, @"◀", sz}, {{pad.x, pad.y - d}, 8192, @"▲", sz}, {{pad.x + d, pad.y}, 16384, @"▶", sz}, {{pad.x, pad.y + d}, 32768, @"▼", sz},
        {{x + w * .05 - shift, bottom}, 16, @"L3", sz}, {{x + w * .95 + shift, bottom}, 32, @"R3", sz}};
    for (int i = 0; i < kButtonCount; i++) b[i] = all[i];
}

- (void)buttons:(TouchButton *)b {
    [self baseButtons:b];
    for (int i = 0; i < kButtonCount; i++) {
        NSValue *o = offsets[[NSString stringWithFormat:@"%llu", (unsigned long long)b[i].bit]];
        if (o) { CGPoint d = o.CGPointValue; b[i].at.x += d.x; b[i].at.y += d.y; }
    }
}

- (uint64_t)buttonAt:(CGPoint)p {
    TouchButton b[kButtonCount]; [self buttons:b]; CGFloat hit = self.hitRadius; uint64_t bits = 0;
    for (int i = 0; i < kButtonCount; i++) if (hypot(p.x - b[i].at.x, p.y - b[i].at.y) < MIN(hit, b[i].size * .75)) bits |= b[i].bit;
    return bits;
}

/* One source of truth for every rect: drawRect: and the touch handlers both build this. */
- (TouchLayout)geometry {
    TouchLayout g;
    CGRect a = self.area;
    CGFloat top = CGRectGetMinY(a) + a.size.height * .12;   // the − / + line, top centre of the safe area
    g.gear = CGRectMake(CGRectGetMidX(a) - 22, top - 22, 44, 44);
    CGFloat w = MIN(CGRectGetWidth(a) - 24, 320);
    // 44-point rows where they fit; an iPhone's landscape height would clip a 9-row panel, so the rows shrink instead.
    CGFloat rh = kPanelRows * 44 + 16 > a.size.height ? (a.size.height - 16) / kPanelRows : 44;
    CGFloat h = kPanelRows * rh + 16;
    g.panel = CGRectMake(CGRectGetMidX(a) - w / 2, CGRectGetMidY(a) - h / 2, w, h);
    for (int i = 0; i < kPanelRows; i++)
        g.rows[i] = CGRectMake(CGRectGetMinX(g.panel) + 10, CGRectGetMinY(g.panel) + 8 + i * rh, w - 20, rh);
    g.sizePlus = CGRectMake(CGRectGetMaxX(g.rows[kRowSize]) - 44, CGRectGetMinY(g.rows[kRowSize]), 44, rh);
    g.sizeMinus = CGRectMake(CGRectGetMinX(g.sizePlus) - 44, CGRectGetMinY(g.rows[kRowSize]), 44, rh);
    return g;
}

static void stick_axes(CGPoint from, CGPoint to, CGFloat radius, int32_t *x, int32_t *y) {
    CGFloat dx = to.x - from.x, dy = from.y - to.y, dist = hypot(dx, dy);
    if (dist > radius) { dx *= radius / dist; dy *= radius / dist; }
    *x = (int32_t)(dx / radius * 32767); *y = (int32_t)(dy / radius * 32767);
}

- (void)updateState {
    RuntimeGamepadState s = {.connected = 1}; CGFloat radius = self.stickRadius;
    for (UITouch *t in points.keyEnumerator) {
        CGPoint p = [points objectForKey:t].CGPointValue; NSValue *left = [leftOrigins objectForKey:t], *right = [rightOrigins objectForKey:t];
        if (left) stick_axes(left.CGPointValue, p, radius, &s.lx, &s.ly);
        else if (right) stick_axes(right.CGPointValue, p, radius, &s.rx, &s.ry);
        else s.buttons |= [self buttonAt:p];
    }
    runtime_touch_pad_set(&s); [self setNeedsDisplay];
}

- (void)saveOffsets {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (!offsets.count) { [d removeObjectForKey:kTouchOffsets]; return; }
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:offsets.count];
    [offsets enumerateKeysAndObjectsUsingBlock:^(NSString *bit, NSValue *v, BOOL *stop) {
        (void)stop; CGPoint o = v.CGPointValue;
        out[bit] = [NSString stringWithFormat:@"%.1f,%.1f", o.x, o.y];
    }];
    [d setObject:out forKey:kTouchOffsets];
}

- (void)gearTap {
    if (editing) {   // the gear shows ✓ in edit mode: leave it and keep the new positions
        editing = NO; [self saveOffsets]; [self suppress];
    } else if (assigning) [self closeRemap];   // the subscreen closes the same way the panel does
    else if (panelOpen) panelOpen = NO;
    else { panelOpen = YES; [self suppress]; }   // the panel owns the input while it is open
    [self setNeedsDisplay];
}

- (void)panelTap:(CGPoint)p layout:(TouchLayout)g {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (CGRectContainsPoint(g.rows[kRowEnable], p)) {
        enabled = !enabled; [d setBool:enabled forKey:kTouchEnabled];
        if (!enabled) [self suppress];   // switching off sends one neutral state
    } else if (CGRectContainsPoint(g.rows[kRowSize], p)) {
        if (CGRectContainsPoint(g.sizeMinus, p)) scale = MAX(.6, round((scale - .1) * 10) / 10.0);
        else if (CGRectContainsPoint(g.sizePlus, p)) scale = MIN(1.6, round((scale + .1) * 10) / 10.0);
        else return;
        [d setFloat:scale forKey:kTouchScale];
    } else if (CGRectContainsPoint(g.rows[kRowAspect], p)) {
        /* The game's own cycle (runtime.h): TOTK fit -> 21:9 -> 16:9, BotW fill <-> 16:9. Persist the binary choice:
           any step but 16:9 is "fill" (a 21:9 step degrades to fill at relaunch). A tap that cannot change anything —
           TOTK launched with TOTK_ASPECT=0, so the key-4 slot was never installed and the toggle returns 0 — re-arms
           fill for the next launch instead of being a dead end (the label stays 16:9: this session does not change). */
        int step = runtime_aspect_toggle() ? runtime_aspect_step() : -1;
        [d setBool:step != 0 forKey:kAspectFill];
    } else if (CGRectContainsPoint(g.rows[kRowScreen], p)) {
        static const int heights[] = {540, 720, 1080, 0};   // 0 = the screen's native pixels
        const char *e = getenv("TOTK_IOS_DRAWABLE_H");
        int cur = e ? (int)strtol(e, NULL, 10) : 720, i = 0;   // 720: frontend_ios.m's default
        while (i < 3 && heights[i] != cur) i++;                 // an unknown value (a devicectl env) starts at 540
        int next = heights[(i + 1) % 4];
        char buf[16]; snprintf(buf, sizeof buf, "%d", next);
        setenv("TOTK_IOS_DRAWABLE_H", buf, 1);
        [d setInteger:next forKey:kDrawableH];
        runtime_ios_sync_drawable(self.superview);   // live: rebuilds the drawable; runtime_aspect_view follows its shape
    }
#ifndef GAME_BOTW
    else if (CGRectContainsPoint(g.rows[kRowRender], p)) {
        /* The scene size for the next launch: the patch reads TOTK_RENDER_RES when the game module loads. */
        static NSString *const presets[] = {nil, @"960x540", @"1280x720", @"1600x900"};   // nil = Auto
        NSString *cur = [d stringForKey:kRenderRes];
        int idx = 0;
        for (int i = 1; i < 4; i++) if (presets[i] && [cur isEqualToString:presets[i]]) idx = i;
        if (presets[(idx + 1) % 4]) [d setObject:presets[(idx + 1) % 4] forKey:kRenderRes];
        else [d removeObjectForKey:kRenderRes];   // Auto: no key, the phone's default applies (game_patches_v143.c)
    }
#endif
    else if (CGRectContainsPoint(g.rows[kRowHud], p)) {
        [d setInteger:fps_overlay_toggle_hints() forKey:kHudMode];   // live: the overlay reads the mode every frame
    } else if (CGRectContainsPoint(g.rows[kRowMotion], p)) {
        int next = (int)(([d integerForKey:kIpadMotion] + 1) % 5);   // No → iPad → Mando R → Mando L → Auto
        [d setInteger:motion_ios_set(next) forKey:kIpadMotion];   // live; iPad skipped to 0 where device motion is unavailable
    } else if (CGRectContainsPoint(g.rows[kRowAmiibo], p)) {
        panelOpen = NO; [self setNeedsDisplay];
        amiibo_ios_present(0);
    } else if (CGRectContainsPoint(g.rows[kRowAssign], p)) {
        [self openRemap];
    } else if (CGRectContainsPoint(g.rows[kRowEdit], p)) {
        panelOpen = NO; editing = YES; [self suppress];
    } else if (CGRectContainsPoint(g.rows[kRowReset], p)) {   // reset: positions and size, never the enable flag
        [offsets removeAllObjects]; scale = 1;
        [d setFloat:1 forKey:kTouchScale]; [d removeObjectForKey:kTouchOffsets];
    } else if (CGRectContainsPoint(g.rows[kRowClose], p)) panelOpen = NO;
    else return;
    [self setNeedsDisplay];
}

/* ---- The "Assign buttons" subscreen: the panel's style, one row per Switch action plus Volver ---- */
- (CGRect)remapPanel {
    CGRect a = self.area;
    int rows = kButtonCount + 1;   // the 16 Switch actions (the bits the pad shows) + Volver
    CGFloat w = MIN(CGRectGetWidth(a) - 24, 320);
    CGFloat rh = rows * 44 + 16 > a.size.height ? (a.size.height - 16) / rows : 44;   // an iPhone's height shrinks the rows
    CGFloat h = rows * rh + 16;
    return CGRectMake(CGRectGetMidX(a) - w / 2, CGRectGetMidY(a) - h / 2, w, h);
}
- (CGRect)remapRow:(int)index {
    CGRect p = [self remapPanel];
    CGFloat rh = (CGRectGetHeight(p) - 16) / (kButtonCount + 1);
    return CGRectMake(CGRectGetMinX(p) + 10, CGRectGetMinY(p) + 8 + index * rh, CGRectGetWidth(p) - 20, rh);
}
- (void)openRemap {
    assigning = YES; armedBit = -1; panelOpen = NO;
    [self suppress];   // the subscreen owns the input while it is open, like the panel
    remapPad = self;
    runtime_gamepad_remap_set_callback(remap_fired);
    [self setNeedsDisplay];
}
- (void)closeRemap {
    assigning = NO; armedBit = -1;
    runtime_gamepad_remap_set_callback(NULL);
    runtime_gamepad_remap_cancel();   // closing while armed must not bind the next press later
    remapPad = nil;
}
- (void)remapFired { armedBit = -1; [self setNeedsDisplay]; }
- (void)remapTap:(CGPoint)p {
    for (int i = 0; i <= kButtonCount; i++)
        if (CGRectContainsPoint([self remapRow:i], p)) {
            if (i == kButtonCount) [self closeRemap];   // Volver, like the panel's Cerrar
            else {
                runtime_gamepad_remap_cancel();   // re-arming another row replaces the capture
                armedBit = runtime_gamepad_remap_arm(i) == 0 ? i : -1;
            }
            [self setNeedsDisplay];
            return;
        }
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    TouchLayout g = [self geometry];
    // The gear first: a settings tap must not reveal or feed the pad.
    for (UITouch *t in touches)
        if (CGRectContainsPoint(g.gear, [t locationInView:self])) { [self gearTap]; return; }
    if (assigning) {
        for (UITouch *t in touches) {
            CGPoint p = [t locationInView:self];
            if (CGRectContainsPoint([self remapPanel], p)) [self remapTap:p];
            else { [self closeRemap]; [self setNeedsDisplay]; break; }   // a tap outside closes, like the panel
        }
        return;
    }
    if (panelOpen) {
        for (UITouch *t in touches) {
            CGPoint p = [t locationInView:self];
            if (CGRectContainsPoint(g.panel, p)) [self panelTap:p layout:g];
            else { panelOpen = NO; [self setNeedsDisplay]; break; }   // a tap outside closes the panel
        }
        return;
    }
    if (editing) {
        for (UITouch *t in touches) {
            if (dragTouch) break;
            CGPoint p = [t locationInView:self]; TouchButton b[kButtonCount]; [self buttons:b];
            CGFloat hit = self.hitRadius;
            for (int i = 0; i < kButtonCount; i++)
                if (hypot(p.x - b[i].at.x, p.y - b[i].at.y) < MIN(hit, b[i].size * .75)) { dragTouch = t; dragBit = b[i].bit; break; }
        }
        return;
    }
    if (!enabled) return;
    concealed = NO; [hideTimer invalidate]; hideTimer = nil;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self]; NSValue *v = [NSValue valueWithCGPoint:p]; [points setObject:v forKey:t];
        if ([self buttonAt:p]) continue;
        [(p.x < CGRectGetMidX(self.bounds) ? leftOrigins : rightOrigins) setObject:v forKey:t];
    }
    [self updateState];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (editing) {
        if (dragTouch && [touches containsObject:dragTouch]) {
            CGPoint p = [dragTouch locationInView:self]; TouchButton b[kButtonCount]; [self baseButtons:b];
            for (int i = 0; i < kButtonCount; i++) if (b[i].bit == dragBit) {   // offset = finger − base position
                offsets[[NSString stringWithFormat:@"%llu", (unsigned long long)dragBit]] =
                    [NSValue valueWithCGPoint:CGPointMake(p.x - b[i].at.x, p.y - b[i].at.y)];
                break;
            }
            [self setNeedsDisplay];
        }
        return;
    }
    if (panelOpen || assigning || !enabled) return;
    for (UITouch *t in touches) [points setObject:[NSValue valueWithCGPoint:[t locationInView:self]] forKey:t];
    [self updateState];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    for (UITouch *t in touches) {
        if (t == dragTouch) dragTouch = nil;
        [points removeObjectForKey:t]; [leftOrigins removeObjectForKey:t]; [rightOrigins removeObjectForKey:t];
    }
    [self updateState]; [self hideLater];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self touchesEnded:touches withEvent:event]; }
- (void)safeAreaInsetsDidChange { [super safeAreaInsetsDidChange]; [self setNeedsDisplay]; }

static void draw_stick(CGContextRef c, CGPoint o, CGPoint p, CGFloat r, CGFloat knobSize) {
    int32_t x, y; stick_axes(o, p, r, &x, &y); CGContextStrokeEllipseInRect(c, CGRectMake(o.x - r, o.y - r, 2 * r, 2 * r));
    CGPoint k = CGPointMake(o.x + x / 32767.0 * r, o.y - y / 32767.0 * r);
    CGRect knob = CGRectMake(k.x - knobSize / 2, k.y - knobSize / 2, knobSize, knobSize);
    CGContextFillEllipseInRect(c, knob); CGContextStrokeEllipseInRect(c, knob);
}

static void draw_row(NSString *text, CGRect r, NSDictionary *attrs, BOOL right) {
    CGSize z = [text sizeWithAttributes:attrs];
    CGFloat x = right ? CGRectGetMaxX(r) - z.width - 6 : CGRectGetMinX(r) + 6;
    [text drawAtPoint:CGPointMake(x, CGRectGetMidY(r) - z.height / 2) withAttributes:attrs];
}

- (void)drawPanel:(CGContextRef)c layout:(TouchLayout)g {
    (void)c;
    [[UIColor colorWithWhite:.07 alpha:.88] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:g.panel cornerRadius:16] fill];
    BOOL en = english_ui();
    UIFont *font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    NSDictionary *lab = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.92]};
    NSDictionary *val = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.55]};
    draw_row(en ? @"Touch controls" : @"Controles táctiles", g.rows[kRowEnable], lab, NO);
    draw_row(enabled ? (en ? @"ON" : @"Sí") : (en ? @"OFF" : @"No"), g.rows[kRowEnable], val, YES);
    draw_row(en ? @"Size" : @"Tamaño", g.rows[kRowSize], lab, NO);
    draw_row(en ? @"Aspect" : @"Aspecto", g.rows[kRowAspect], lab, NO);
    draw_row(aspect_label(), g.rows[kRowAspect], val, YES);
    draw_row(en ? @"Screen resolution" : @"Resolución de pantalla", g.rows[kRowScreen], lab, NO);
    draw_row(drawable_label(), g.rows[kRowScreen], val, YES);
    NSDictionary *note = @{NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium],
                           NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.45]};
#ifndef GAME_BOTW
    /* The label like every other row; on the right the size over the restart note — the patch reads TOTK_RENDER_RES
       when the game module loads, so the choice lands at the next launch. */
    draw_row(en ? @"Internal resolution" : @"Resolución interna", g.rows[kRowRender], lab, NO);
    CGRect nr = g.rows[kRowRender], top = CGRectMake(CGRectGetMinX(nr), CGRectGetMinY(nr), CGRectGetWidth(nr), CGRectGetHeight(nr) - 16);
    draw_row(render_label(), top, val, YES);
    draw_row(en ? @"on restart" : @"al reiniciar",
             CGRectMake(CGRectGetMinX(nr), CGRectGetMaxY(nr) - 16, CGRectGetWidth(nr), 16), note, YES);
#endif
    draw_row(@"HUD / Info", g.rows[kRowHud], lab, NO);
    draw_row(hud_label(), g.rows[kRowHud], val, YES);
    draw_row(en ? @"Gyro" : @"Giroscopio", g.rows[kRowMotion], lab, NO);
    CGRect mr = g.rows[kRowMotion], mtop = CGRectMake(CGRectGetMinX(mr), CGRectGetMinY(mr), CGRectGetWidth(mr), CGRectGetHeight(mr) - 16);
    draw_row(motion_label(), mtop, val, YES);
    draw_row(motion_note(), CGRectMake(CGRectGetMinX(mr), CGRectGetMaxY(mr) - 16, CGRectGetWidth(mr), 16), note, YES);
    draw_row(@"Amiibo\u2026", g.rows[kRowAmiibo], lab, NO);
    draw_row(en ? @"Assign buttons" : @"Asignar botones", g.rows[kRowAssign], lab, NO);
    draw_row(en ? @"Move buttons" : @"Mover botones", g.rows[kRowEdit], lab, NO);
    draw_row(en ? @"Reset" : @"Reiniciar", g.rows[kRowReset], lab, NO);
    draw_row(en ? @"Close" : @"Cerrar", g.rows[kRowClose], lab, NO);
    // The stepper: [−] <percent> [+] inside the Tamaño row.
    NSDictionary *step = @{NSFontAttributeName: [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold],
                           NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.9]};
    for (NSString *sign in @[@"−", @"+"]) {
        CGRect r = [sign isEqualToString:@"−"] ? g.sizeMinus : g.sizePlus;
        CGSize z = [sign sizeWithAttributes:step];
        [sign drawAtPoint:CGPointMake(CGRectGetMidX(r) - z.width / 2, CGRectGetMidY(r) - z.height / 2) withAttributes:step];
    }
    NSString *pct = [NSString stringWithFormat:@"%ld%%", lround(scale * 100)];
    CGSize z = [pct sizeWithAttributes:val];
    CGFloat mid = (CGRectGetMinX(g.sizeMinus) + CGRectGetMaxX(g.sizePlus)) / 2;
    [pct drawAtPoint:CGPointMake(mid - z.width / 2, CGRectGetMidY(g.rows[kRowSize]) - z.height / 2) withAttributes:val];
}

- (void)drawRemap:(CGContextRef)c {
    (void)c;
    CGRect panel = [self remapPanel];
    [[UIColor colorWithWhite:.07 alpha:.88] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:panel cornerRadius:16] fill];
    BOOL en = english_ui();
    UIFont *font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    NSDictionary *lab = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.92]};
    NSDictionary *val = @{NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.55]};
    for (int i = 0; i < kButtonCount; i++) {
        draw_row(action_label(i), [self remapRow:i], lab, NO);
        draw_row(i == armedBit ? (en ? @"…press a button" : @"…presiona un botón") : binding_label(i),
                 [self remapRow:i], val, YES);
    }
    draw_row(en ? @"Back" : @"Volver", [self remapRow:kButtonCount], lab, NO);
}

- (void)drawRect:(CGRect)rect {
    (void)rect; CGContextRef c = UIGraphicsGetCurrentContext(); UIColor *ink = [UIColor colorWithWhite:1 alpha:.32];
    TouchLayout g = [self geometry];
    // One fill for every button and knob, set before each fill: drawing a label leaves the context's fill colour at the
    // label's, which once made every button after A (the first drawn) brighter than A and the stick knobs.
    CGColorRef fill = ink.CGColor;
    if (editing || (!concealed && enabled)) {
        CGContextSetStrokeColorWithColor(c, (editing ? [UIColor colorWithWhite:1 alpha:.85] : ink).CGColor);
        CGContextSetFillColorWithColor(c, fill); CGContextSetLineWidth(c, 2);
        CGFloat r = self.stickRadius, knob = kButtonSize * scale;
        // Each stick is drawn where its finger went down, or at its resting place while idle.
        if (!leftOrigins.count) { CGPoint rest = [self restingStick:NO]; draw_stick(c, rest, rest, r, knob); }
        if (!rightOrigins.count) { CGPoint rest = [self restingStick:YES]; draw_stick(c, rest, rest, r, knob); }
        for (UITouch *t in leftOrigins.keyEnumerator) draw_stick(c, [leftOrigins objectForKey:t].CGPointValue, [points objectForKey:t].CGPointValue, r, knob);
        for (UITouch *t in rightOrigins.keyEnumerator) draw_stick(c, [rightOrigins objectForKey:t].CGPointValue, [points objectForKey:t].CGPointValue, r, knob);
        NSDictionary *attrs = @{NSFontAttributeName: [UIFont systemFontOfSize:MIN(24, MAX(12, 15 * scale)) weight:UIFontWeightSemibold],
                                NSForegroundColorAttributeName: ink};
        TouchButton b[kButtonCount]; [self buttons:b];
        for (int i = 0; i < kButtonCount; i++) {
            CGFloat size = b[i].size; CGRect box = CGRectMake(b[i].at.x - size / 2, b[i].at.y - size / 2, size, size);
            CGContextSetFillColorWithColor(c, fill); CGContextFillEllipseInRect(c, box); CGContextStrokeEllipseInRect(c, box);
            CGSize z = [b[i].label sizeWithAttributes:attrs]; [b[i].label drawAtPoint:CGPointMake(b[i].at.x - z.width / 2, b[i].at.y - z.height / 2) withAttributes:attrs];
        }
        if (editing) {   // one-line hint, low in the safe area
            NSString *hint = english_ui() ? @"Drag the buttons to move them" : @"Arrastrá los botones para moverlos";
            NSDictionary *h = @{NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightMedium],
                                NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:.7]};
            CGSize z = [hint sizeWithAttributes:h]; CGRect a = self.area;
            [hint drawAtPoint:CGPointMake(CGRectGetMidX(a) - z.width / 2, CGRectGetMaxY(a) - a.size.height * .06 - z.height / 2) withAttributes:h];
        }
    }
    if (assigning) [self drawRemap:c];
    else if (panelOpen) [self drawPanel:c layout:g];
    /* The gear is drawn last, and even while hidden or off: settings stay one tap away. */
    BOOL dim = (concealed || !enabled) && !editing && !panelOpen && !assigning;
    UIColor *gearInk = [UIColor colorWithWhite:1 alpha:dim ? .4 : .7];
    NSDictionary *gearAttrs = @{NSFontAttributeName: [UIFont systemFontOfSize:26 weight:UIFontWeightMedium],
                                NSForegroundColorAttributeName: gearInk};
    NSString *glyph = editing ? @"✓" : @"⚙";
    CGSize z = [glyph sizeWithAttributes:gearAttrs];
    [glyph drawAtPoint:CGPointMake(CGRectGetMidX(g.gear) - z.width / 2, CGRectGetMidY(g.gear) - z.height / 2) withAttributes:gearAttrs];
}
@end
