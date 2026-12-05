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

- [ ] T1 — touch_pad.m: enable/disable toggle, size scale (0.6–1.6, ±0.1), edit mode (drag buttons,
      persisted per-button offsets), settings panel (gear at top-center), NSUserDefaults persistence,
      Spanish/English labels; controller reveal/hide behavior preserved when enabled.
      Check: `xcrun --sdk iphoneos clang -fsyntax-only -fobjc-arc -target arm64-apple-ios26.0
      -I games/totk/runtime -I games/totk/ios/Sources games/totk/ios/Sources/touch_pad.m` exits 0.
- [ ] T2 — rsync repo → both work folders (prepare_work excludes: extracted, rewritten, build, analysis,
      .venv, tooling, user-data); confirm `ios/tools/build_ipa.py` in the work tree matches the repo.
- [ ] T3 — build TOTK iOS app: `python3.14 games/totk/ios/tools/build_ipa.py --tree ~/Games/TOTK_build/totk
      --out ~/Games/iPad/TOTK.app --version v143 --logs ~/Games/TOTK_build/logs --app-name TOTK
      --bundle-id org.macnativegames.totk --image-outside` (run with cwd=tree as build_app.py does).
      Check: exit 0, `~/Games/iPad/TOTK.app` + `TOTK-shader-seed/` exist.
- [ ] T4 — build BotW iOS app: same with `--tree ~/Games/BotW_build/totk --version botw160
      --app-name BotW --bundle-id org.macnativegames.botw`. Check: exit 0, app + seed exist.
- [ ] T5 — user adds Apple ID in Xcode (question gate before install).
- [ ] T6 — install both: `python3.14 games/totk/ios/tools/install_device.py <app> --device "iPad de Jonathan"
      --game-data <tree>/extracted/<version>/romfs/romfs.bin`. Check: both commands print `installed.`
- [ ] T7 — work-unit commit(s) of the touch_pad.m feature + this document on the current branch
      (`feat/amiibo-support`), Conventional Commit, no AI attribution; record hashes here.
      RDD assess if enabled.
- [ ] T8 — user verifies on the iPad: game boots, touch controls toggle works, size/position edit
      persists across relaunch, controller connects and hides the overlay.

## Acceptance criteria

- Both apps appear on the iPad home screen and launch to the title screen.
- Touch overlay: gear opens the panel; disabling it stops all touch input (controller play); size and
  dragged positions survive force-quit + relaunch.
- When enabled with no controller, behavior matches the current README layout (Switch-style).

## Forecast

~250–350 authored lines in one ObjC file + this doc; no PR requested (work-unit commits only).

## Progress / evidence

- (T7 commit hashes go here.)
