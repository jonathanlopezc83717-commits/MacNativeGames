/* The game's six-axis sensor (runtime/motion_fusion.c) on iOS, from one chosen source (the panel's "Giroscopio" row,
   touch_pad.m; TOTK_IPAD_MOTION in NSUserDefaults, restored by main.m):
     0 off, 1 the iPad itself, 2 the right Joy-Con, 3 the left Joy-Con, 4 auto (right, combined/full, left, then iPad).
   iPad: CoreMotion device motion. Controller: GameController's GCMotion (runtime/gamepad_feedback.m is Mac-only and
   compiles stubs here). Both are fed exactly like the Mac controller path -- gravity + user acceleration in G, rotation
   rate in rad/s. Raw CMDeviceMotion needs no permission prompt; NSMotionUsageDescription sits in Info.plist in case the
   OS ever enforces it (project.yml).
   Joy-Con side: from productCategory / vendorName ("Joy-Con (L)", "Joy-Con (R)"); a combined pair or any other
   controller with a gyro counts as "full" and stands in for either side. Clone controllers may report a GCMotion whose
   samples are all zeros (as an 8BitDo did on the Mac, gamepad_feedback.m:188); iOS has no public HID path to read the
   sensor another way, so such a controller is marked unusable after a second of zeros and the choice moves on (auto)
   or waits for another controller (an explicit side). Every step is logged under [motion]. */
#import <CoreMotion/CoreMotion.h>
#import <GameController/GameController.h>
#include <stdio.h>
#include "runtime.h"

enum { SRC_OFF, SRC_IPAD, SRC_RIGHT, SRC_LEFT, SRC_AUTO, SRC_COUNT };
enum { SIDE_FULL, SIDE_RIGHT, SIDE_LEFT };

static int source;                    /* main queue */
static CMMotionManager *ipad;         /* main queue; non-nil = the iPad feeds */
static GCController *pad;             /* main queue; the controller that feeds */
static NSHashTable<GCController *> *zeroPads;   /* controllers whose GCMotion only ever gave zeros */
static uint64_t zeroSince;            /* pad's handler queue (main) */
static BOOL padSeen;

static void apply(GCController *gone);

static const char *pad_name(GCController *c) { return (c.vendorName ?: c.productCategory ?: @"controller").UTF8String; }
static int side_of(GCController *c) {
    NSString *s = [NSString stringWithFormat:@"%@ %@", c.productCategory ?: @"", c.vendorName ?: @""];
    if ([s containsString:@"(L/R)"]) return SIDE_FULL;
    BOOL l = [s containsString:@"(L)"] || [s localizedCaseInsensitiveContainsString:@"left"];
    BOOL r = [s containsString:@"(R)"] || [s localizedCaseInsensitiveContainsString:@"right"];
    return r && !l ? SIDE_RIGHT : l && !r ? SIDE_LEFT : SIDE_FULL;
}
static BOOL has_gyro(GCController *c) { return c.motion && c.motion.hasRotationRate; }

/* The controller the source asks for now, nil if none is connected (gone: just disconnected, still listed). */
static GCController *pick(GCController *gone) {
    GCController *right = nil, *left = nil, *full = nil;
    for (GCController *c in GCController.controllers) {
        if (c == gone || !has_gyro(c) || [zeroPads containsObject:c]) continue;
        switch (side_of(c)) {
        case SIDE_RIGHT: if (!right) right = c; break;
        case SIDE_LEFT: if (!left) left = c; break;
        default: if (!full) full = c; break;
        }
    }
    switch (source) {
    case SRC_RIGHT: return right ?: full;
    case SRC_LEFT: return left ?: full;
    case SRC_AUTO: return right ?: full ?: left;
    default: return nil;
    }
}

/* ---- iPad ---- */
static BOOL ipad_start(void) {
    if (ipad) return YES;
    CMMotionManager *m = [CMMotionManager new];
    if (!m.deviceMotionAvailable) { fprintf(stderr, "[motion] iPad device motion unavailable\n"); return NO; }
    ipad = m;
    m.deviceMotionUpdateInterval = 1.0 / 60.0;
    runtime_motion_deadzone_default(1.2);   /* before the first feed, like the HID path (gamepad_feedback.m) */
    [m startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *d, NSError *e) {
        (void)e;
        double acc[3] = {d.gravity.x + d.userAcceleration.x, d.gravity.y + d.userAcceleration.y, d.gravity.z + d.userAcceleration.z};
        double gyro[3] = {d.rotationRate.x, d.rotationRate.y, d.rotationRate.z};
        runtime_motion_feed(acc, gyro, runtime_now_ns());
    }];
    runtime_motion_live(1);
    fprintf(stderr, "[motion] iPad device motion feed on\n");
    return YES;
}
static void ipad_stop(void) {
    if (!ipad) return;
    [ipad stopDeviceMotionUpdates]; ipad = nil;
    fprintf(stderr, "[motion] iPad device motion feed off\n");
}

/* ---- controller ---- */
static void pad_sample(GCController *c, GCMotion *m) {   /* the controller's handler queue (main) */
    if (!c || c != pad) return;
    GCAcceleration a = m.acceleration;
    if (m.hasGravityAndUserAcceleration) { a.x = m.gravity.x + m.userAcceleration.x; a.y = m.gravity.y + m.userAcceleration.y; a.z = m.gravity.z + m.userAcceleration.z; }
    const double acc[3] = {a.x, a.y, a.z}, gyro[3] = {m.rotationRate.x, m.rotationRate.y, m.rotationRate.z};
    if (!padSeen) {   /* a real sensor never reads exactly zero on all six axes */
        if (!acc[0] && !acc[1] && !acc[2] && !gyro[0] && !gyro[1] && !gyro[2]) {
            uint64_t now = runtime_now_ns();
            if (!zeroSince) zeroSince = now;
            else if (now - zeroSince > 1000000000ull) {
                fprintf(stderr, "[motion] %s: GameController's motion has been all zeros for a second; this controller's gyro "
                                "can't be read on iOS, so it is skipped\n", pad_name(c));
                [zeroPads addObject:c];
                dispatch_async(dispatch_get_main_queue(), ^{ apply(nil); });
            }
            return;
        }
        padSeen = YES;
        fprintf(stderr, "[motion] %s: live gyro data: acc (%+.2f %+.2f %+.2f) G, gyro (%+.3f %+.3f %+.3f) rad/s\n",
                pad_name(c), acc[0], acc[1], acc[2], gyro[0], gyro[1], gyro[2]);
    }
    runtime_motion_feed(acc, gyro, runtime_now_ns());
}
static void pad_start(GCController *c) {
    GCMotion *m = c.motion;
    if (m.sensorsRequireManualActivation) m.sensorsActive = YES;
    pad = c; zeroSince = 0; padSeen = NO;
    runtime_motion_deadzone_default(0);   /* as the Mac's GameController path */
    __weak GCController *weak = c;
    m.valueChangedHandler = ^(GCMotion *changed) { pad_sample(weak, changed); };
    runtime_motion_live(1);
    static const char *const sides[] = {"full/combined", "right", "left"};
    fprintf(stderr, "[motion] %s (%s, %s side): motion sensors on (gyro%s)\n", pad_name(c), (c.productCategory ?: @"?").UTF8String,
            sides[side_of(c)], m.hasGravityAndUserAcceleration ? ", gravity" : ", acceleration");
}
static void pad_stop(void) {
    if (!pad) return;
    GCMotion *m = pad.motion;
    m.valueChangedHandler = nil;
    if (m.sensorsRequireManualActivation) m.sensorsActive = NO;
    fprintf(stderr, "[motion] %s: motion sensors off\n", pad_name(pad));
    pad = nil;
}

/* Bring the running feeds in line with the source (main queue). */
static void apply(GCController *gone) {
    GCController *want = source >= SRC_RIGHT ? pick(gone) : nil;
    BOOL wantIpad = source == SRC_IPAD || (source == SRC_AUTO && !want);
    if (pad != want) { pad_stop(); if (want) pad_start(want); }
    if (!wantIpad) ipad_stop();
    else if (!ipad_start() && source == SRC_IPAD) source = SRC_OFF;
    if (!pad && !ipad) runtime_motion_live(0);
    if (source >= SRC_RIGHT && !pad && !ipad) fprintf(stderr, "[motion] waiting for a controller with a working gyro\n");
}

static void observe_once(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        zeroPads = [NSHashTable weakObjectsHashTable];
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserverForName:GCControllerDidConnectNotification object:nil queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *n) {
            GCController *c = n.object;
            fprintf(stderr, "[motion] connected: %s (%s), gyro %s\n", pad_name(c), (c.productCategory ?: @"?").UTF8String,
                    has_gyro(c) ? "reported" : "none");
            apply(nil);
        }];
        [center addObserverForName:GCControllerDidDisconnectNotification object:nil queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *n) {
            GCController *c = n.object;
            if (c == pad) pad_stop();
            [zeroPads removeObject:c];   /* reconnected later: try it again */
            apply(c);
        }];
    });
}

/* Set the source (SRC_*); returns the source to persist: SRC_OFF where the iPad was asked for but has no device motion.
   A controller source stays chosen with no controller connected and starts when one arrives. */
int motion_ios_set(int src) {
    observe_once();
    source = src >= 0 && src < SRC_COUNT ? src : SRC_OFF;
    apply(nil);
    return source;
}

/* For the panel: what feeds now -- 0 nothing, 1 the iPad, 2 a controller (*name: its name). */
int motion_ios_active(const char **name) {
    if (pad) { if (name) *name = pad_name(pad); return 2; }
    return ipad ? 1 : 0;
}
