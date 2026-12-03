# Cellsim · Micro Era

[Chinese edition](README_CN.md)

---

> Cellsim is an open-source Flutter incremental game with a pure-Dart simulation core and 437 procedurally drawn cell portraits — no sprites, no Flame engine.

**Cellsim** is a fluorescence-microscopy-style incremental game about cell evolution.
Start from a single drop of protoplasm, harvest `φ` by tapping the viewport, buy the
first hydrothermal vent, climb an evolution tree through ten eras, meet the symbolic
line `σ` in era 8, and finally recrystallize observations into core `◇`.

Every creature is a parametric vector portrait drawn by `CellPortrait` with
`CustomPainter` — no sprite sheets. Names, descriptions, colors, achievements and
balance tables live in JSONL under `assets/content/`; adding content usually means
adding a line, not editing Dart.

Current baseline: **v1.13.7+23**.

### Screenshots

Screenshots and development evidence are not shipped in this source-only repository.

### Features

1. **Harvest and automation** — tap the viewport for `φ`; generators produce while
   idle with `×1 / ×10 / MAX`.
2. **Evolution tree** — 437 nodes grouped by era and line, rendered by one
   `CustomPainter` with pan and zoom. Same-line nodes cluster; different eras spread
   apart. Tap a node for details and unlocks.
3. **Two currencies** — the bio line has 317 nodes / 117 generators; the symbolic line
   has 120 nodes / 50 generators and starts in era 8, producing `σ`.
4. **Ten eras** — primordial soup → unicellular → multicellular → ocean → land →
   dinosaurs → mammals → primates → civilization → singularity.
5. **Dish** — drag owned species into the viewport. Pairs within normalized distance
   `≤ 0.22` grant +6% each, up to 10 pairs (×1.6).
6. **Prestige** — `pendingCore = floor(sqrt(protoplasm / 1e9))`, multiplier
   `1 + 0.05 × sqrt(core)`; double-confirm prevents accidental resets.
7. **Achievements and logs** — 150 observation-style achievements and 40 numbered
   microscope logs. No talking narrator character.
8. **Offline progress** — settled only after 60+ seconds away, capped at 8 hours.
9. **Accessibility** — reduced motion and Okabe–Ito blue/yellow color-blind mode
   (`φ/σ` become `◼/●`).

### Quick start

Requires Flutter `3.50.1 stable` / Dart `3.14.0`. Android builds also need JDK 17 and
Android SDK 34+.

```bash
flutter pub get

flutter run -d windows          # desktop
flutter run -d android          # device or emulator

flutter build windows --release
flutter build apk --release
```

The project uses `package:material_ui/material_ui.dart` (Flutter 3.50.1 removed the
old `material.dart` entry point). `publish_to: 'none'` prevents accidental pub.dev
publishing. Signing keys are not included in this repository.

### Controls

| Action | Input |
|---|---|
| Harvest protoplasm | Click the viewport, or `Space` |
| Switch page | `1` / `2` / `3` |
| Close an overlay | `Esc` |
| Place a species | Drag an owned generator into the viewport |
| Node details | Click a node in the tree; hover or long-press in the viewport |
| Prestige | Enter the singularity tab and click confirm within 8 seconds |
| Save management | Settings panel: export / import / reset / clear dish |

### Layout and performance

- No Flame engine: native `CustomPainter` plus `AnimationController`; Flame is only
  evaluated if ≥300 sprites exceed 16 ms.
- Pure-Dart rules live in `packages/sim_core`, independently tested with `dart test`.
- Per-sprite `saveLayer` was removed; portraits use `high / medium / low / minimal`
  LOD and viewport/list/detail have `RepaintBoundary`. The 500-sprite probe is 6.00 ms.
- Saves are written atomically (temp → read-back → rename) with `.bak` fallback.

### Content and validation

Content tables are JSONL (one object per line; `//` and blank lines ignored).
Current scale: **437 nodes / 167 generators / 150 achievements / 40 logs**.

```bash
dart run tools/validate_content.dart
dart run tools/check_quota.dart
dart run tools/scan_banned.dart --all
dart run tools/sim_speed.dart

flutter analyze
flutter test
```

`tools/android_verify.sh` runs T1–T6 on a rootable emulator. Production Android
devices cannot `adb root`, so save-file assertions are emulator-only; real-device
checks use UI screenshots and version inspection.

### Downloads

**The remote repository ships source only: static verification in CI, no packages,
no Release assets.** Build locally with the commands in *Quick start*. Local outputs
are `dist/cellsim-<version>-windows-x64.zip`, `dist/cellsim-<version>-release.apk`
and `dist/SHA256SUMS-<version>.txt`; Linux remains CI-only by project constraint.

Verify a local checksum from inside `dist/` (avoid a `dist/` path prefix):

```bash
cd dist && sha256sum -c SHA256SUMS-1.13.7.txt
```

### Documentation

This public repository ships source code only. Build and verification commands are
listed above; development notes, decisions and acceptance evidence are kept out of
the public history.

### Licensing

- **Code** (`lib/`, `packages/`, `tools/`, `shaders/`): MIT — see [LICENSE](LICENSE).
- **Content** (`assets/content/`): CC BY-SA 4.0 — see [LICENSE-CONTENT.md](LICENSE-CONTENT.md).

The mechanics belong to the idle/incremental genre. Expression — names, copy, colors,
shapes, layout, narrative frame and balance tables — is original to this project.
