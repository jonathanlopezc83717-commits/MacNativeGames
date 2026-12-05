#import "touch_pad.h"
#import <GameController/GameController.h>
#include <math.h>
#include "runtime.h"

/* Layout inside the safe area (clear of the iPhone's notch, rounded corners and home indicator), like a Switch
   controller: ZL/L and R/ZR along the top with − and + between them, and two columns mirroring each other: on the left
   the d-pad above the left stick, on the right A/B/X/Y above the camera stick. Each stick is drawn at its resting place
   until a finger takes it; the sticks sit a little toward the middle. L3 / R3 (stick press) are in the bottom corners,
   under ZL / ZR.
   A touch that misses every button is a stick, centred where the finger went down: the left stick on the left half,
   the camera (right stick) on the right half. Bits are the Npad buttons. While a game controller is connected the layer
   is hidden; a touch shows it and works as usual, and it hides again 3 seconds after the last finger lifts.
   A gear at the top centre opens a settings panel (enable, size, rearrange, reset); rearranging enters an edit mode
   whose per-button offsets are kept in NSUserDefaults, as are the enable flag and the size. */
typedef struct { CGPoint at; uint64_t bit; NSString *label; CGFloat size; } TouchButton;
/* Every rect, computed in one place and shared by drawRect: and the touch hit-test. */
typedef struct {
    CGRect gear;                 // settings gear, top centre, between − and +
    CGRect panel, rows[5];       // the settings panel and its five rows
    CGRect sizeMinus, sizePlus;  // the Tamaño row's stepper
} TouchLayout;
enum { kButtonCount = 16 };
static const CGFloat kButtonSize = 46;
static const NSTimeInterval kHideAfter = 3;   // seconds after the last finger lifts, with a controller connected
static NSString *const kTouchEnabled = @"TOTKTouchEnabled", *kTouchScale = @"TOTKTouchScale",
                  *kTouchOffsets = @"TOTKTouchOffsets";

static BOOL english_ui(void) { return [NSLocale.preferredLanguages.firstObject hasPrefix:@"en"]; }   // the same rule as main.m's zh check

@implementation TOTKTouchPad {
    NSMapTable<UITouch *, NSValue *> *points;
    NSMapTable<UITouch *, NSValue *> *leftOrigins;    // where each left-stick touch went down
    NSMapTable<UITouch *, NSValue *> *rightOrigins;   // the same for the camera stick
    BOOL gamepad, concealed;                          // a controller is connected; the layer is hidden for it
    NSTimer *hideTimer;
    BOOL enabled, panelOpen, editing;                 // touch controls on; settings panel; button-move mode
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
    CGFloat w = MIN(CGRectGetWidth(a) - 24, 320), h = 5 * 44 + 16;
    g.panel = CGRectMake(CGRectGetMidX(a) - w / 2, CGRectGetMidY(a) - h / 2, w, h);
    for (int i = 0; i < 5; i++)
        g.rows[i] = CGRectMake(CGRectGetMinX(g.panel) + 10, CGRectGetMinY(g.panel) + 8 + i * 44, w - 20, 44);
    g.sizePlus = CGRectMake(CGRectGetMaxX(g.rows[1]) - 44, CGRectGetMinY(g.rows[1]), 44, 44);
    g.sizeMinus = CGRectMake(CGRectGetMinX(g.sizePlus) - 44, CGRectGetMinY(g.rows[1]), 44, 44);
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
    } else if (panelOpen) panelOpen = NO;
    else { panelOpen = YES; [self suppress]; }   // the panel owns the input while it is open
    [self setNeedsDisplay];
}

- (void)panelTap:(CGPoint)p layout:(TouchLayout)g {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    if (CGRectContainsPoint(g.rows[0], p)) {
        enabled = !enabled; [d setBool:enabled forKey:kTouchEnabled];
        if (!enabled) [self suppress];   // switching off sends one neutral state
    } else if (CGRectContainsPoint(g.rows[1], p)) {
        if (CGRectContainsPoint(g.sizeMinus, p)) scale = MAX(.6, round((scale - .1) * 10) / 10.0);
        else if (CGRectContainsPoint(g.sizePlus, p)) scale = MIN(1.6, round((scale + .1) * 10) / 10.0);
        else return;
        [d setFloat:scale forKey:kTouchScale];
    } else if (CGRectContainsPoint(g.rows[2], p)) {
        panelOpen = NO; editing = YES; [self suppress];
    } else if (CGRectContainsPoint(g.rows[3], p)) {   // reset: positions and size, never the enable flag
        [offsets removeAllObjects]; scale = 1;
        [d setFloat:1 forKey:kTouchScale]; [d removeObjectForKey:kTouchOffsets];
    } else if (CGRectContainsPoint(g.rows[4], p)) panelOpen = NO;
    else return;
    [self setNeedsDisplay];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    TouchLayout g = [self geometry];
    // The gear first: a settings tap must not reveal or feed the pad.
    for (UITouch *t in touches)
        if (CGRectContainsPoint(g.gear, [t locationInView:self])) { [self gearTap]; return; }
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
    if (panelOpen || !enabled) return;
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
    draw_row(en ? @"Touch controls" : @"Controles táctiles", g.rows[0], lab, NO);
    draw_row(enabled ? (en ? @"ON" : @"Sí") : (en ? @"OFF" : @"No"), g.rows[0], val, YES);
    draw_row(en ? @"Size" : @"Tamaño", g.rows[1], lab, NO);
    draw_row(en ? @"Move buttons" : @"Mover botones", g.rows[2], lab, NO);
    draw_row(en ? @"Reset" : @"Reiniciar", g.rows[3], lab, NO);
    draw_row(en ? @"Close" : @"Cerrar", g.rows[4], lab, NO);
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
    [pct drawAtPoint:CGPointMake(mid - z.width / 2, CGRectGetMidY(g.rows[1]) - z.height / 2) withAttributes:val];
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
    if (panelOpen) [self drawPanel:c layout:g];
    /* The gear is drawn last, and even while hidden or off: settings stay one tap away. */
    BOOL dim = (concealed || !enabled) && !editing && !panelOpen;
    UIColor *gearInk = [UIColor colorWithWhite:1 alpha:dim ? .4 : .7];
    NSDictionary *gearAttrs = @{NSFontAttributeName: [UIFont systemFontOfSize:26 weight:UIFontWeightMedium],
                                NSForegroundColorAttributeName: gearInk};
    NSString *glyph = editing ? @"✓" : @"⚙";
    CGSize z = [glyph sizeWithAttributes:gearAttrs];
    [glyph drawAtPoint:CGPointMake(CGRectGetMidX(g.gear) - z.width / 2, CGRectGetMidY(g.gear) - z.height / 2) withAttributes:gearAttrs];
}
@end
