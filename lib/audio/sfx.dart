/// 极简音效层：目前只有「暴击」一声。
///
/// 实现方式：走 `cellsim/sfx` 这个 MethodChannel，Android 端用 SoundPool
/// （`MainActivity.kt`）播放 `res/raw/crit.wav`。音源由 `tools/gen_sfx.py` 合成，
/// 与项目"美术全部程序生成、零第三方素材"的取向一致。
///
/// 为什么不用 audioplayers：它的 Android 工程把 buildscript 钉在 AGP 7.3.1 +
/// Kotlin 1.7.10，本机反复出现这些 Maven 构件下载后变 NUL 字节
/// （`Could not parse POM`），构建直接失败。而我们要的只是"播一个 260ms 的 wav"，
/// 原生十几行就够，还省 39 个传递依赖。
///
/// 三条约束：
///   1. 测试 / 无该通道的平台（Windows、Linux、web）**整体静默**：
///      `MissingPluginException` 不能冒到 UI 层；
///   2. 不 await：调用点在点击回调里，等通道返回会拖慢同帧浮字；
///   3. 首次调用即预热（SoundPool 在 Activity 创建时就 load 好了）。
library;

import 'package:flutter/services.dart';

class Sfx {
  Sfx._();

  static const MethodChannel _channel = MethodChannel('cellsim/sfx');

  /// 通道不可用时置真，避免每次点击都抛一次异常。
  static bool _unavailable = false;

  /// 预留：界面启动时调一次，便于以后换成"显式预热"的实现。
  static Future<void> warmUp() async {
    // 当前实现里 SoundPool 在 Activity 创建时就完成了 load，这里无需动作。
  }

  /// v1.11：背景音乐开关（程序合成的古典风格 WAV，Android 端循环播放）。
  /// 其它平台无该通道 → 静默，与 crit 同一套降级策略。
  static void music({required bool enabled, double volume = 0.28}) {
    if (_unavailable) return;
    _channel.invokeMethod<void>('music', <String, Object?>{
      'enabled': enabled,
      'volume': volume,
    }).catchError((Object _) {
      _unavailable = true;
    });
  }

  /// 播一次暴击音。失败一律静默 —— 没声音是小事，崩掉是大事。
  static void crit({bool enabled = true}) {
    if (!enabled || _unavailable) return;
    _channel.invokeMethod<void>('crit', <String, Object?>{
      'volume': 0.55,
    }).catchError((Object _) {
      _unavailable = true;
    });
  }

  /// 供设置页与测试读取。
  static bool get available => !_unavailable;
}
