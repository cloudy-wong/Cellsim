// 文件路径: test/bgm_test.dart
// 用途: v1.13.10 背景音乐曲库的纯逻辑断言。
//
// 用户要求：「背景音乐不能单曲循环，要至少 10 首；时代解锁/重大变更时自动切换」。
// 这里只测「时代 → 曲目」的映射与曲库完整性，不碰原生通道（测试环境里那条
// 通道不存在，Sfx 会静默降级，正好可以安全调用）。

import 'dart:io';

import 'package:cellsim/audio/bgm.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('曲库至少 10 首，且文件都在 assets 里', () {
    expect(Bgm.tracks.length, greaterThanOrEqualTo(10));
    expect(Bgm.tracks.toSet().length, Bgm.tracks.length, reason: '曲目不能重复');
    for (final String key in Bgm.tracks) {
      final File f = File('assets/audio/bgm/$key.wav');
      expect(f.existsSync(), isTrue, reason: '缺少音频文件 $key.wav');
      expect(f.lengthSync(), greaterThan(200000), reason: '$key.wav 太短，可能是空文件');
    }
  });

  test('每个时代对应不同曲目，且相邻时代一定换曲', () {
    final List<String> perEra = <String>[
      for (int era = 1; era <= 10; era++) Bgm.trackForEra(era),
    ];
    expect(perEra.toSet().length, 10, reason: '10 个时代应各有一首不同的曲子');
    for (int i = 1; i < perEra.length; i++) {
      expect(
        perEra[i],
        isNot(perEra[i - 1]),
        reason: '第 ${i + 1} 时代应换曲，不该与第 $i 时代相同',
      );
    }
  });

  test('时代号越界时夹到两端，不抛异常', () {
    expect(Bgm.trackForEra(0), Bgm.tracks.first);
    expect(Bgm.trackForEra(-3), Bgm.tracks.first);
    expect(Bgm.trackForEra(99), Bgm.tracks.last);
  });

  test('syncToEra 换曲后 current 跟着变，重复同一时代不重复切换', () {
    Bgm.resetForTest();
    Bgm.syncToEra(1, enabled: true);
    expect(Bgm.current, Bgm.trackForEra(1));

    Bgm.syncToEra(1, enabled: true);
    expect(Bgm.current, Bgm.trackForEra(1));

    Bgm.syncToEra(5, enabled: true);
    expect(Bgm.current, Bgm.trackForEra(5));
    expect(Bgm.current, isNot(Bgm.trackForEra(1)));
  });

  test('关掉音乐后仍记住当前曲目，重新打开沿用同一首', () {
    Bgm.resetForTest();
    Bgm.syncToEra(3, enabled: true);
    final String? before = Bgm.current;
    Bgm.setEnabled(false);
    expect(Bgm.enabled, isFalse);
    Bgm.setEnabled(true);
    expect(Bgm.current, before);
  });
}
