```text
███████╗ ███████╗██╗     ██╗     ███████╗██╗███╗   ███╗
██╔════╝ ██╔════╝██║     ██║     ██╔════╝██║████╗ ████║
██║      █████╗  ██║     ██║     ███████╗██║██╔████╔██║
██║      ██╔══╝  ██║     ██║     ╚════██║██║██║╚██╔╝██║
╚██████╗ ███████╗███████╗███████╗███████║██║██║ ╚═╝ ██║
 ╚═════╝ ╚══════╝╚══════╝╚══════╝╚══════╝╚═╝╚═╝     ╚═╝
 ```

**A fluorescence-microscopy incremental game about cell evolution.**

![Flutter](https://img.shields.io/badge/Flutter-3.50.1-02569B?logo=flutter)
![Dart](https://img.shields.io/badge/Dart-3.14-0175C2?logo=dart)
![Portraits](https://img.shields.io/badge/portraits-437-7B1FA2)
![License](https://img.shields.io/badge/license-MIT-2E7D32)
![Content](https://img.shields.io/badge/content-CC%20BY--SA%204.0-1565C0)
![Platforms](https://img.shields.io/badge/platform-Windows%20%7C%20Android%20%7C%20Linux-424242)

[English](README.md) · [简体中文](README_CN.md)

---

Start from a single drop of protoplasm. Tap the viewport to harvest `φ`, buy the first
hydrothermal vent, climb an evolution tree through ten eras, meet the symbolic line `σ`
in era 8, and recrystallize your observations into core `◇`.

Every creature is a parametric vector portrait drawn by `CellPortrait` with
`CustomPainter` — no sprite sheets. Names, descriptions, colors, achievements and
balance tables live in JSONL under `assets/content/`; adding content means adding a
line, not editing Dart.

```text
$ flutter run -d windows
  portraits  437 / 437 ...................................... ok
  content    437 nodes · 167 generators · 150 achievements ... ok

observe>  tap viewport                    φ +1
observe>  buy hydrothermal vent           automation online
tree>     era 1 → era 10                  σ appears at era 8
```

## Features

1. **Harvest and automation** — tap the viewport for `φ`; generators produce while
   idle with `×1 / ×10 / MAX`.
2. **Evolution tree** — 437 nodes grouped by era and line, drawn by one `CustomPainter`
   with pan and zoom. Same-line nodes cluster; different eras spread apart.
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
10. **Languages** — Simplified Chinese and English for the UI, species, achievements
   and logs; switch from Settings.

## Quick start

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
publishing.

## Controls

| Action | Input |
|---|---|
| Harvest protoplasm | Click the viewport, or `Space` |
| Switch page | `1` / `2` / `3` |
| Close an overlay | `Esc` |
| Place a species | Drag an owned generator into the viewport |
| Node details | Click a node in the tree; hover or long-press in the viewport |
| Prestige | Enter the singularity tab and click confirm within 8 seconds |
| Save management | Settings panel: export / import / reset / clear dish |

## Layout and performance

- No Flame engine: native `CustomPainter` plus `AnimationController`.
- Pure-Dart rules live in `packages/sim_core`, independently tested with `dart test`.
- Portraits use `high / medium / low / minimal` LOD; viewport, list and detail have
  `RepaintBoundary`. The 500-sprite probe is 6.00 ms.
- Saves are written atomically (temp → read-back → rename) with `.bak` fallback.

## Content and validation

Content tables are JSONL (one object per line; `//` and blank lines ignored).

```bash
dart run tools/validate_content.dart
dart run tools/check_quota.dart
dart run tools/scan_banned.dart --all
dart run tools/sim_speed.dart

flutter analyze
flutter test
```

## Local build outputs

```text
dist/cellsim-<version>-windows-x64.zip
dist/cellsim-<version>-release.apk
dist/SHA256SUMS-<version>.txt
```

Verify a checksum from inside `dist/`:

```bash
sha256sum -c SHA256SUMS-<version>.txt
```

## Licensing

- **Code** (`lib/`, `packages/`, `tools/`, `shaders/`): MIT — see [LICENSE](LICENSE).
- **Content** (`assets/content/`): CC BY-SA 4.0 — see [LICENSE-CONTENT.md](LICENSE-CONTENT.md).

The mechanics belong to the idle/incremental genre. Expression — names, copy, colors,
shapes, layout, narrative frame and balance tables — is original to this project.
