# ODD — iPad port: touch controls + both games on the iPad Pro M4

## Objective

Let the user play their two built games (Tears of the Kingdom 1.4.3, Breath of the Wild 1.6.0) on a new
iPad Pro M4 (iPad16,4, "iPad de Jonathan", iPadOS 26, paired, Developer Mode on), with iOS touch controls
that can be turned off (physical controller), and whose buttons are adjustable in size and position.

## Problem / Why

The Mac `.app` bundles cannot run on iPadOS; both games must be rebuilt as unsigned iOS `.app` folders
from the existing work folders and signed/installed with the user's Apple ID. The stock touch pad
(`games/totk/ios/Sources/touch_pad.m`) is fixed-layout, always-on, and has no settings: the user wants an
explicit enable/disable (controller vs. screen play) plus per-button size and position adjustment.

## Scope

- IN: `games/totk/ios/Sources/touch_pad.m` feature (enable toggle, size scale, per-button position edit,
  persisted in NSUserDefaults); rsync of repo sources into both work folders; direct
  `ios/tools/build_ipa.py` runs for `v143` and `botw160` with `--image-outside`; sign + install both apps
  on the iPad via `ios/tools/install_device.py` (needs the user's Apple ID in Xcode).
- OUT: Mac app changes; BotW 1.9.0; saves migration Mac→iPad; visionOS; gyro; per-stick position editing;
  any change to `frontend.m` / other dirty files already in the tree (amiibo-browser work — leave alone).

## Constraints

- Work folders `~/Games/TOTK_build`, `~/Games/BotW_build` (APFS); outputs on APFS only (exFAT breaks codesign).
- Game inputs at their recorded paths are partly gone (BotW combined XCI deleted) — reuse the existing
  verified extractions; do NOT re-run `build_app.py` extraction (its `identify_game` step needs the
  original files). `build_ipa.py` consumes the prepared tree only.
- TDD off (session decision). Checks: clang syntax check on touch_pad.m; both `build_ipa.py` runs exit 0;
  `install_device.py` installs both apps.
- Signing: user must add their Apple ID in Xcode › Settings › Accounts (Personal Team); no Apple
  Development certificate exists on this Mac yet. Free signing = 7 days, re-run install to renew.
- Artifacts/UI copy: Spanish labels (project precedent: amiibo browser), English when the preferred
  language starts with `en`. Code/comments in English.
- RDD status to be read before the work-unit commit (`gentle-ai review mode status`).
- Route: touch feature = delegated writer (long-session backstop, non-trivial single file); builds/install
  = inline bounded bash.

## Checklist

- [x] T1 — touch_pad.m: enable/disable toggle, size scale (0.6–1.6, ±0.1), edit mode (drag buttons,
      persisted per-button offsets), settings panel (gear at top-center), NSUserDefaults persistence,
      Spanish/English labels; controller reveal/hide behavior preserved when enabled.
      Check: `xcrun --sdk iphoneos clang -fsyntax-only -fobjc-arc -target arm64-apple-ios26.0
      -I games/totk/runtime -I games/totk/ios/Sources games/totk/ios/Sources/touch_pad.m` exits 0 — PASS.
- [x] T2 — rsync repo → both work folders (prepare_work excludes: extracted, rewritten, build, analysis,
      .venv, tooling, user-data); build_ipa.py + touch_pad.m + shader_list in work trees match repo — PASS.
- [x] T3 — build TOTK iOS app: exit 0 → `~/Games/iPad/TOTK.app` + `TOTK-shader-seed/` (first run hit the
      60-min tool timeout mid compile_seed at 20,600/33,264; re-run resumed from the
      `shader-seed.ios-metallibs` cache and finished).
- [x] T4 — build BotW iOS app: exit 0 → `~/Games/iPad/BotW.app` + `BotW-shader-seed/` — PASS.
- [x] T5 — user added Apple ID in Xcode; Apple Development certificate created (team WPVF55K688).
- [x] T6 — TOTK installed (first devicectl attempt hit device-disconnect 4000/4016 while iPad was locked;
      the app had landed — verified via `devicectl device info apps` — then game data 16/16 parts + seed
      pushed, DONE). BotW `install_device.py` exit 0, printed `installed.` (15/15 parts, one socket retry
      recovered; seed pack pushed). Logs: ~/Games/iPad/install-totk.log, install-botw.log, push-data.log.
- [x] T7 — commit `3790e63d` (touch_pad.m + this doc) on feat/amiibo-support. RDD assess (base
      1ef167f9, committed-only, untracked excluded): risk **medium** (executable_change), 334 lines,
      review_due false (under_budget) → deferred to slice close per ODD medium rule.
- [x] T8a — first verification found the pink/magenta screen (both games). Root cause: the packaged
      shader seed was chain `totk-native-v7-unverified` while the code expects `v8` (commit ae8f4f4d
      bumped the chain after the seed was prepared) → seed identity rejected at startup → iOS cannot
      translate during play → 105k+ skipped draws → magenta. Fix: re-ran prepare_shader_seed for
      v143 (33,272 shaders) and botw160 (21,385), rebuilt both IPAs, pushed both v8 seeds to the
      device (logs: ~/Games/iPad/push-seeds.log). Also fixed a compile_seed.py tmp-file race
      (thread id in tmp name) and added a build_ipa.py guard that fails fast on seed/code chain
      mismatch (commit `4a423b2e`); RDD 4-lens review approved (lineage review-357baea94953a152,
      acknowledged, authority burned; advisory-only findings: guard fails open if the header define
      is absent, manifest parsed multiple times).
- [ ] T8b — user relaunches both games on the iPad: seed unpacks once (~1-2 min first launch), then
      title screen renders without magenta; gear toggle, size/position edit, controller hide test.

## Acceptance criteria

- Both apps appear on the iPad home screen and launch to the title screen.
- Touch overlay: gear opens the panel; disabling it stops all touch input (controller play); size and
  dragged positions survive force-quit + relaunch.
- When enabled with no controller, behavior matches the current README layout (Switch-style).

## Forecast

~250–350 authored lines in one ObjC file + this doc; no PR requested (work-unit commits only).

## Progress / evidence

- (T7 commit hashes go here.)
