/* The iPad's own motion sensors for the game's six-axis sensor (runtime/motion_fusion.c): CoreMotion device motion,
   fed exactly like the Mac controller path (runtime/gamepad_feedback.m) — gravity + user acceleration in G, rotation
   rate in rad/s. Raw CMDeviceMotion needs no permission prompt; NSMotionUsageDescription sits in Info.plist in case
   the OS ever enforces it (project.yml). Off by default: the panel row (touch_pad.m) toggles it, main.m restores it
   at launch. No device motion (visionOS): the call returns 0 and nothing feeds. */
#import <CoreMotion/CoreMotion.h>
#include <stdio.h>
#include "runtime.h"

static CMMotionManager *motion;   /* main queue */

/* 1 = the feed is running (already was, or started now), 0 = off or no device motion on this device. */
int motion_ios_set(int on) {
    if (on) {
        if (motion) return 1;
        CMMotionManager *m = [CMMotionManager new];
        if (!m.deviceMotionAvailable) { fprintf(stderr, "[motion] device motion unavailable: feed stays off\n"); return 0; }
        motion = m;
        m.deviceMotionUpdateInterval = 1.0 / 60.0;
        runtime_motion_deadzone_default(1.2);   /* before the first feed, like the HID path (gamepad_feedback.m) */
        [m startDeviceMotionUpdatesToQueue:NSOperationQueue.mainQueue withHandler:^(CMDeviceMotion *d, NSError *e) {
            (void)e;
            double acc[3] = {d.gravity.x + d.userAcceleration.x, d.gravity.y + d.userAcceleration.y, d.gravity.z + d.userAcceleration.z};
            double gyro[3] = {d.rotationRate.x, d.rotationRate.y, d.rotationRate.z};
            runtime_motion_feed(acc, gyro, runtime_now_ns());
        }];
        runtime_motion_live(1);
        fprintf(stderr, "[motion] device motion feed on\n");
        return 1;
    }
    [motion stopDeviceMotionUpdates];
    motion = nil;
    runtime_motion_live(0);
    return 0;
}
