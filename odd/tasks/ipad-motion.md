# ODD — iPad motion: feed the iPad's own accelerometer/gyro into the game's six-axis sensor

## Objective

Add a settings option on the iPad apps (TOTK + BotW) that feeds the iPad's own motion sensors
(CoreMotion device motion: gravity + user acceleration, rotation rate) into the game's six-axis
sensor, so motion aiming works with the iPad itself (no controller motion needed).

## Problem / Why

The Mac build already feeds controller motion into the game (`runtime_motion_feed` in
`runtime/motion_fusion.c`, source in `runtime/gamepad_feedback.m`), but on iOS
`gamepad_feedback.m` compiles only stubs (`#if !TARGET_OS_OSX`, lines 23–27): the six-axis device
is exposed to the game yet never receives a sample, so `runtime_motion_read` always returns the
still state. README 277: "iPhone and iPad have no gyro aiming yet." The user asked for the iPad's
accelerometer to reach the game's accelerometer/motion input.

## Scope

- IN: new `games/totk/ios/Sources/motion_ios.m` (CoreMotion feed + start/stop API),
  `games/totk/ios/Sources/touch_pad.m` (panel row), `games/totk/ios/Sources/main.m`
  (restore persisted state at launch), `games/totk/ios/tools/build_ipa.py` (link CoreMotion),
  `games/totk/ios/project.yml` (`NSMotionUsageDescription`), `README.md` (drop the
  "no gyro aiming yet" caveat), this doc.
- OUT: Mac `runtime/gamepad_feedback.m` / `frontend.m` / `input.c` (frontend.m and input.c are
  dirty with amiibo work — do NOT touch), `motion_fusion.c`, `hid_feedback.c`, Settings.bundle,
  per-controller motion on iOS (controller HID six-axis stays a Mac path), visionOS-specific UI.

## Constraints

- Work folders `~/Games/TOTK_build`, `~/Games/BotW_build`; outputs `~/Games/iPad/`.
  Do NOT re-run `build_app.py` extraction; `build_ipa.py` consumes the prepared tree.
- TDD off (session decision carried from ipad-settings). Checks per task:
  `xcrun --sdk iphoneos clang -fsyntax-only` on touched ObjC/C files (target
  `arm64-apple-ios26.0`, `-fobjc-arc`, include dirs `-I games/totk/runtime -I games/totk/ios/Sources`),
  both `build_ipa.py` runs exit 0, `install_device.py` exits 0.
- Artifacts/UI copy: Spanish labels, English when preferred language starts with `en`
  (project precedent: `touch_pad.m` `english_ui()`). Code/comments English.
- RDD status read before each work-unit commit (`gentle-ai review mode status`); RDD globally on.
- Route: one delegated writer (all files are iOS-side and non-trivial); rsync/build/install =
  inline bounded bash after the writer returns.
- Delivery: work-unit commit(s) on the current branch (`feat/amiibo-support` — stage only this
  feature's files; the dirty amiibo files stay unstaged); forecast ≈ 150–200 authored lines →
  one work unit, no PR (same as ipad-port / ipad-settings).

## Design decisions (settled)

- **Feed**: new `motion_ios.m` owns a `CMMotionManager` with `startDeviceMotionUpdates`
  (device motion available check first). Per sample: `acc = gravity + userAcceleration` (G),
  `gyro = rotationRate` (rad/s) → `runtime_motion_feed(acc, gyro, runtime_now_ns())` +
  `runtime_motion_live(1)` — the exact conversion of `gamepad_feedback.m:172-186` (Mac path).
  Frame: CoreMotion device frame matches the Switch six-axis convention on paper
  (x right, y top, z out of screen, face-up z ≈ −1 G — `motion_fusion.c:3-5`); verify on device,
  `TOTK_GYRO_AXES` remains the escape hatch. On start call
  `runtime_motion_deadzone_default(1.2)` (HID-style dead zone; no iOS caller exists today).
- **Toggle = feed on/off, live**: panel row "Movimiento (iPad)" cycles Off ↔ On. On: start
  device-motion updates + `runtime_motion_live(1)`. Off: stop updates +
  `runtime_motion_live(0)` (freshness in `motion_fusion.c:149` also degrades to still by
  itself). The six-axis *device* stays exposed as today (`TOTK_GYRO` default-on), so the game
  still sees a controller; no `setenv` needed and no next-launch semantics.
- **Persistence**: NSUserDefaults key (same pattern as HUD row `kHudMode`), restored in
  `main.m` at launch (start the feed if it was on) — before/after `startGame` does not matter
  for the feed, but restore must happen in `didFinishLaunching`.
- **Row placement**: gear panel row in BOTH `GAME_BOTW` and TOTK enum branches of
  `touch_pad.m` (`rows[10]` → `rows[11]`); geometry auto-scales. Copy the HUD row tap/draw
  pattern (`touch_pad.m:321-322`, `485-486`, label helper with `english_ui()`).
- **Linking**: add `CoreMotion` to the frameworks list (`build_ipa.py:154`) and
  `NSMotionUsageDescription` to `project.yml` info properties (raw CMDeviceMotion normally does
  not prompt, but the key is required if the OS ever enforces it — crash without it).
- **visionOS**: the same build script builds visionOS; guard so a platform without usable
  device motion (or a missing framework) degrades to the row showing Off/unavailable instead of
  crashing — runtime `[CMMotionManager isDeviceMotionAvailable]` check covers it; verify the
  framework links for `--platform visionos` (if it fails there, exclude the file for visionOS
  in `project.yml`/build script rather than dropping the feature).
- **Default**: Off (current behavior preserved); the user turns it on from the panel once.
- **Both games**: the runtime feed is shared (no `GAME_BOTW` guard needed in `motion_ios.m`);
  only the panel row must exist in both enum branches.

## Checklist

- [ ] W1-T1 — `motion_ios.m`: CMMotionManager feed (availability check, conversion, live flag,
      dead-zone default), `motion_ios_start/stop` API reading no globals beyond the manager,
      stop-on-dealloc/background-safe (gap guard at `motion_fusion.c:119` handles suspend).
      Check: clang fsyntax-only exits 0.
- [ ] W2-T2 — `touch_pad.m`: row enum (both branches), tap handler cycling the toggle,
      persisted NSUserDefaults key, label helper (ES/EN), draw row. Geometry `rows[11]`.
      Check: clang fsyntax-only exits 0.
- [ ] W3-T3 — `main.m`: read the key in `didFinishLaunching`, start feed if On.
      Check: clang fsyntax-only exits 0.
- [ ] W4-T4 — `build_ipa.py` + `project.yml`: link CoreMotion, add usage description.
      Check: both `build_ipa.py` runs exit 0 (after rsync).
- [ ] T5 — rsync repo → both work folders; `build_ipa.py` v143 exit 0; `build_ipa.py` botw160
      exit 0; `install_device.py` both apps exit 0.
- [ ] T6 — README: replace the "iPhone and iPad have no gyro aiming yet" caveat (EN + ZH
      sections at lines ~277 / ~584) with the new panel-row behavior.
- [ ] T7 — work-unit commit + RDD assess; update this doc with evidence.

## Acceptance criteria

- Panel row appears in both apps; toggling On starts feeding iPad motion: with motion controls
  enabled in-game, aiming (bow / Ultrahand) follows tilting/turning the iPad; toggling Off
  stops it (aim freezes to still-controller within ~200 ms).
- Choice survives relaunch (restore at launch).
- Face-up check on device: gravity ≈ z −1 G (log line during bring-up).
- Both apps rebuilt and reinstalled; visionOS build unaffected (or degrades honestly).

## Forecast

~150–200 authored lines across 5 files + this doc; one work-unit commit; no PR.

## Progress / evidence

- (commit hashes go here)
