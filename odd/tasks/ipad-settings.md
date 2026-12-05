# ODD — iPad settings: aspect, resolution, HUD minimize, Joy-Con button assignment

## Objective

Extend the already-installed iPad apps (TOTK 1.4.3 + BotW 1.6.0, iPad Pro M4) with four user-requested
settings: selectable aspect ratio, selectable resolution (output and internal render, as separate
controls), a minimize/hide control for the on-screen shader & pipeline titles, and an in-app button
assignment UI for when two Switch Joy-Cons are connected.

## Problem / Why

The user plays on the iPad and the current build exposes no settings for these: aspect is fixed by
build-time behavior (TOTK fills the screen, BotW keeps 16:9 with bars on iPad), resolution is fixed by
env defaults chosen at build/launch, the shader/pipeline overlay is always visible (the key-4/key-1
cycle triggers are keyboard-only stubs on iOS), and the controller remap table (`controllerMap`) can
only be changed through a `TOTK_CONTROLS` file that iOS never reads.

## Scope

- IN: `games/totk/ios/Sources/touch_pad.m` (gear panel rows + remap subscreen),
  `games/totk/ios/Sources/main.m` (read NSUserDefaults → setenv before start),
  `games/totk/runtime/gamepad.m` (NSUserDefaults-backed remap + capture-mode binding),
  `games/totk/third_party/d2r_gfx/gfx/nvn/fps_overlay.{c,h}` (hud-mode setter for restore),
  `games/totk/runtime/game_patches_botw.c` (fill-screen aspect on iPad, currently refused),
  rsync → `build_ipa.py` for `v143` + `botw160` → `install_device.py` both apps.
- OUT: Mac `frontend.m` / `input.c` (dirty with amiibo-browser work — do NOT touch),
  Settings.bundle, gyro, per-stick editing, any new dependency.

## Constraints

- Work folders `~/Games/TOTK_build`, `~/Games/BotW_build` (APFS); outputs `~/Games/iPad/`.
  Do NOT re-run `build_app.py` extraction; `build_ipa.py` consumes the prepared tree.
- TDD off (session decision). Checks per task: `xcrun --sdk iphoneos clang -fsyntax-only` on touched
  ObjC/C files (target arm64-apple-ios26.0, -fobjc-arc, include dirs `-I games/totk/runtime
  -I games/totk/ios/Sources`), both `build_ipa.py` runs exit 0, `install_device.py` exits 0.
- Artifacts/UI copy: Spanish labels, English when preferred language starts with `en`
  (project precedent: touch_pad.m `english_ui()`). Code/comments English.
- RDD status read before each work-unit commit (`gentle-ai review mode status`); RDD is globally on.
- Route: two sequential delegated writers (W1 display settings, W2 Joy-Con remap — both edit
  `touch_pad.m`, so they must NOT run in parallel); builds/install = inline bounded bash.
- Delivery: work-unit commits on the current branch (no PR requested, same as ipad-port);
  forecast > 400 authored lines → commit in two work units (one per writer).

## Design decisions (settled)

- **Aspect**: one panel row cycling the game's existing `runtime_aspect_toggle()` (TOTK: fit → 21:9 →
  16:9; BotW: fill ↔ 16:9). Persist as binary fill/16:9 via `TOTK_ASPECT` env in main.m (unset =
  fill, `16:9` = bars); a session-only 21:9 step on TOTK degrades to fill on relaunch — accepted.
  BotW fill on iPad requires relaxing the `botw_aspect_phone` guard that refuses screens not wider
  than 16:9 (investigate `uw_ui_squeeze` for sub-16:9 ratios before enabling; if UI breaks, BotW row
  stays fill-for-wide-screens only and the limitation is reported honestly).
- **Resolution — output (screen)**: row cycles `TOTK_IOS_DRAWABLE_H` ∈ {540, 720, 1080, native=0}.
  Applied LIVE: setenv + re-call `runtime_ios_sync_drawable(view)` (touch_pad's superview is the
  metal view; safe — it only sets layer drawableSize + reports the view ratio).
- **Resolution — internal render**: row cycles presets (default/960×540, 720p, 900p, 1080p) written
  to NSUserDefaults → setenv `TOTK_RENDER_RES` in main.m before start → applies at NEXT LAUNCH
  (the patch runs at module load). Row label notes restart. BotW's supported values must be verified
  in `game_patches_botw.c` before exposing the row under `GAME_BOTW` (BotW heaps only support scene
  ≤1600×900 — if no range exists, hide the row for BotW and say so).
- **HUD minimize**: panel row cycles `fps_overlay` hud mode Todo → Mínimo (FPS only, hides shader +
  pipeline lines) → Oculto, live via `fps_overlay_toggle_hints()`; add `fps_overlay_set_hud_mode(int)`
  so main.m restores the persisted mode at launch. Persist in NSUserDefaults.
- **Joy-Con assignment**: persist `controllerMap[22]` in NSUserDefaults (key pattern `TOTK…`, same as
  touch pad) when no `TOTK_CONTROLS` file is present; panel row "Asignar botones" opens a subscreen
  listing the 16 `controller_switch_names` actions with their current physical binding; tapping an
  action arms capture mode, the next newly-pressed physical button on any connected controller binds
  it (gamepad.m already computes physical bits each refresh); save + close. Verify how
  `refresh_gamepads` treats two separate GCControllers (paired-as-pair = one controller; two
  individual Joy-Cons = two) and OR their bits if only player 1 is read today.

## Checklist

- [ ] W1-T1 — touch_pad.m: expand gear panel (aspect row, output-res row, render-res row, HUD row;
      keep existing 5 rows; geometry grows from `h = 5*44+16`), NSUserDefaults keys, Spanish/English
      labels, live apply for aspect/HUD/output-res, restart note on render-res row.
      Check: clang fsyntax-only on touch_pad.m exits 0.
- [ ] W1-T2 — main.m: read the new keys → setenv before `startGame` (render res, aspect binary,
      hud mode restore via new `fps_overlay_set_hud_mode`).
      Check: clang fsyntax-only on main.m exits 0.
- [ ] W1-T3 — fps_overlay.c/h: `fps_overlay_set_hud_mode(int)` (atomic store, validates range).
      Check: clang fsyntax-only on fps_overlay.c exits 0.
- [ ] W1-T4 — game_patches_botw.c: investigate `uw_ui_squeeze` + projection for screen ratios
      < 16:9; if sound, relax `botw_aspect_phone` guard so iPad fills; else document why not and
      keep current behavior. Check: clang fsyntax-only exits 0.
- [ ] W2-T5 — gamepad.m: load/save `controllerMap` from NSUserDefaults (fallback order: TOTK_CONTROLS
      file → NSUserDefaults → defaults); capture-mode API (arm → next new physical press → callback);
      verify multi-controller (two Joy-Cons) bit merging. Check: clang fsyntax-only exits 0.
- [ ] W2-T6 — touch_pad.m: "Asignar botones" subscreen (16 action rows, tap-to-arm, live binding
      display, save/cancel). Check: clang fsyntax-only exits 0.
- [ ] T7 — rsync repo → both work folders; `build_ipa.py` v143 exit 0; `build_ipa.py` botw160 exit 0.
- [ ] T8 — `install_device.py` both apps exit 0; seeds already on device (v8, pushed in ipad-port).
- [ ] T9 — work-unit commits (W1, W2) + RDD assess per commit; update this doc.

## Acceptance criteria

- Panel row cycles aspect live: TOTK iPad fill ↔ 16:9 (↔21:9 session); BotW iPad fill ↔ 16:9 if
  T1-T4 allow, otherwise BotW keeps 16:9 and the panel row shows it honestly.
- Output resolution row changes drawable height live (visible sharpness/scale change); internal render
  row takes effect after relaunch and the game starts with the chosen size (log line in console).
- HUD row: Todo shows shader+pipeline titles; Mínimo shows FPS only; Oculto shows nothing; choice
  survives relaunch.
- With 2 Joy-Cons connected (pair or separate): every `controller_switch_names` action can be bound
  to any physical button from the panel; binding survives relaunch and applies in-game.
- Both apps rebuilt and reinstalled on the iPad.

## Forecast

~550–700 authored lines across 5 files + this doc; two work-unit commits; no PR (work-unit commits only).

## Progress / evidence

- (commit hashes go here)
