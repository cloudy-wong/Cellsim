// 文件路径: lib/audio/bgm.dart
// 用途: 背景音乐曲库与「按时代换曲」的唯一入口。
//
// 用户 2026-12-04：「背景音乐不能是单曲循环，要有多份，最少十首。当时代解锁
// 或者重大变更时候，游戏会自动切换音乐，体现解锁和重大变更的感觉。」
//
// 设计：
//   · 曲库 10 首，全部是公有领域 / CC0 / CC BY 的古典录音（出处见
//     assets/audio/NOTICE.md），每首裁成 40s 的可循环片段；
//   · 时代 → 曲目是**一一对应**的：第 1 时代第 1 首……第 10 时代第 10 首，
//     时代推进时曲子自然换掉，不需要额外的「该放哪首」状态机；
//   · 换曲是**交叉过渡**：Android 侧把新曲从 0 音量渐入、旧曲渐出后释放
//     （见 MainActivity.kt 的 music 分支），不是硬切；
//   · 音乐开关与音量统一由这里管，UI 只调 [Bgm.setEnabled] / [Bgm.syncToEra]。

library;

import 'sfx.dart';

class Bgm {
  Bgm._();

  /// 曲库（与 `assets/audio/bgm/<key>.wav` 一一对应）。
  ///
  /// 顺序即时代顺序：越往后越「复杂/宏大」，和物种演化对得上。
  static const List<String> tracks = <String>[
    '01_gymnopdie', // 1 原始汤 · Satie Gymnopédie No.1（CC0）
    '02_gnossienne', // 2 单细胞 · Satie Gnossienne No.1（PD）
    '10_gnossienne2', // 3 多细胞 · Satie Gnossienne No.2（PD）
    '09_gymnopdie3', // 4 海洋 · Satie Gymnopédie No.3（PD）
    '05_prelude', // 5 登陆 · Bach Prelude in C（CC0）
    '07_ave_maria', // 6 恐龙 · Schubert Ave Maria（PD）
    '06_nocturne', // 7 哺乳 · Chopin Nocturne Op.9-2（PD）
    '04_clair', // 8 灵长 · Debussy Clair de lune（PD）
    '03_morning', // 9 文明 · Grieg Morning Mood（PD）
    '08_canon', // 10 奇点 · Pachelbel Canon in D（CC BY 4.0）
  ];

  static const double defaultVolume = 0.28;

  static String? _current;
  static bool _enabled = false;

  /// 某个时代该放哪首。时代号从 1 起，越界就夹到两端（不进游戏内容）。
  static String trackForEra(int era) {
    final int i = (era - 1).clamp(0, tracks.length - 1);
    return tracks[i];
  }

  /// 当前正在放的曲目（测试与调试用）。
  static String? get current => _current;

  /// 打开/关闭音乐。关闭时通知原生侧暂停，下次打开沿用上次的曲目。
  static void setEnabled(bool enabled) {
    _enabled = enabled;
    if (!enabled) {
      Sfx.music(enabled: false);
      return;
    }
    if (_current == null) return; // 还没选曲，等 syncToEra
    Sfx.music(enabled: true, track: _current, volume: defaultVolume);
  }

  /// 切到某个时代的曲目。与当前曲目相同时什么都不做（避免重复 restart）。
  static void syncToEra(int era, {required bool enabled}) {
    final String want = trackForEra(era);
    _enabled = enabled;
    if (!enabled) {
      Sfx.music(enabled: false);
      if (_current != want) _current = want;
      return;
    }
    if (_current == want) {
      // 曲目没变：可能只是从后台回来，确保在播。
      Sfx.music(enabled: true, track: want, volume: defaultVolume);
      return;
    }
    _current = want;
    Sfx.music(enabled: true, track: want, volume: defaultVolume);
  }

  /// 应用进入后台时调用（不改变开关状态，只是暂停）。
  static void pause() => Sfx.music(enabled: false);

  /// 用于测试重置。
  static void resetForTest() {
    _current = null;
    _enabled = false;
  }

  static bool get enabled => _enabled;
}
