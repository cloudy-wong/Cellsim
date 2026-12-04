/// 存档模型 SaveV1。版本化 JSON，带迁移入口。
///
/// 本文件不含文件 IO：读写、原子替换（临时文件 + rename）属宿主职责，
/// 由 app 层的 `SaveStore` 实现，以便内核保持可在 `dart test` 里无盘运行。
library;

import 'errors.dart';

/// 当前存档 schema 版本。任何字段增删都必须 +1 并补迁移函数。
const int kSaveSchemaVersion = 1;

/// 一局游戏的完整可变状态。
class SaveV1 {
  SaveV1({
    this.schemaVersion = kSaveSchemaVersion,
    this.protoplasm = 0,
    this.symbol = 0,
    this.core = 0,
    this.prestigeCount = 0,
    this.eraIndex = 1,
    Map<String, int>? generatorCounts,
    Set<String>? unlockedNodeIds,
    Set<String>? achievementIds,
    this.lastSeenEpochMs = 0,
    this.reducedMotion = false,
    this.colorBlindMode = false,
    this.soundEnabled = true,
    this.locale = 'zh',
    this.onboardingDone = false,
    Map<String, List<double>>? placed,
  })  : generatorCounts = <String, int>{...?generatorCounts},
        unlockedNodeIds = <String>{...?unlockedNodeIds},
        placed = <String, List<double>>{
          for (final MapEntry<String, List<double>> e
              in (placed ?? const <String, List<double>>{}).entries)
            e.key: List<double>.from(e.value),
        },
        achievementIds = <String>{...?achievementIds};

  final int schemaVersion;

  /// 生命层货币。
  double protoplasm;

  /// 智慧层货币，第 8 时代解锁后才有意义。
  double symbol;

  /// 奇点重置产出的永久货币。
  double core;

  int prestigeCount;

  /// 当前时代（1 起）。
  int eraIndex;

  /// 生成器 id → 已购数量。
  final Map<String, int> generatorCounts;

  /// 已解锁节点 id。
  final Set<String> unlockedNodeIds;

  /// 已达成成就 id。
  final Set<String> achievementIds;

  /// 上次退出时间（epoch 毫秒），离线收益的基准。
  int lastSeenEpochMs;

  bool reducedMotion;
  bool colorBlindMode;

  /// 音效开关（v1.2 起：暴击提示音）。
  ///
  /// 默认 **true**。注意 fromJson 用的是 `!= false` 而不是 `== true`：
  /// 老存档里没有这个键，语义应当是"默认开着"，而不是"关着"。
  bool soundEnabled;

  /// 界面与内容语言。老档缺字段时默认中文。
  String locale;

  /// 首引导是否已完成（S8 只出现一次）。
  bool onboardingDone;

  /// 培养皿布局：生成器 id → [x, y]（0..1 归一化坐标，随窗口缩放而保持相对位置）。
  /// 同屏相邻的不同物种互相配对，产生协同加成（L6 标志性设计 A）。
  final Map<String, List<double>> placed;

  int countOf(String generatorId) => generatorCounts[generatorId] ?? 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'protoplasm': protoplasm,
        'symbol': symbol,
        'core': core,
        'prestigeCount': prestigeCount,
        'eraIndex': eraIndex,
        'generatorCounts': generatorCounts,
        'unlockedNodeIds': unlockedNodeIds.toList()..sort(),
        'achievementIds': achievementIds.toList()..sort(),
        'lastSeenEpochMs': lastSeenEpochMs,
        'reducedMotion': reducedMotion,
        'colorBlindMode': colorBlindMode,
        'soundEnabled': soundEnabled,
        'locale': locale,
        'onboardingDone': onboardingDone,
        'placed': placed,
      };

  /// 解析存档。**不抛异常以外的静默降级**：字段缺失按默认值补齐，
  /// 但类型错误一律抛 [ContentException]，由上层决定回退到上一份可用档（F9）。
  static SaveV1 fromJson(Map<String, dynamic> json, {String file = 'save_v1.json'}) {
    final Object? version = json['schemaVersion'];
    if (version is! int) {
      throw ContentException(file, 'schemaVersion 缺失或不是整数');
    }
    if (version > kSaveSchemaVersion) {
      throw ContentException(
        file,
        '存档版本 $version 高于程序支持的 $kSaveSchemaVersion，拒绝加载以免丢字段',
      );
    }
    final SaveV1 save = SaveV1(
      schemaVersion: kSaveSchemaVersion,
      protoplasm: _num(json, 'protoplasm', file),
      symbol: _num(json, 'symbol', file),
      core: _num(json, 'core', file),
      prestigeCount: _int(json, 'prestigeCount', file),
      eraIndex: _int(json, 'eraIndex', file, fallback: 1),
      generatorCounts: _intMap(json, 'generatorCounts', file),
      unlockedNodeIds: _strSet(json, 'unlockedNodeIds', file),
      achievementIds: _strSet(json, 'achievementIds', file),
      lastSeenEpochMs: _int(json, 'lastSeenEpochMs', file),
      reducedMotion: json['reducedMotion'] == true,
      colorBlindMode: json['colorBlindMode'] == true,
      soundEnabled: json['soundEnabled'] != false,
      locale: json['locale'] is String ? json['locale'] as String : 'zh',
      onboardingDone: json['onboardingDone'] == true,
      placed: _placedMap(json, 'placed', file),
    );
    return migrate(save, fromVersion: version);
  }

  /// 迁移入口。v1 是首版，此处为占位；新增版本时在此按 fromVersion 逐级升级。
  static SaveV1 migrate(SaveV1 save, {required int fromVersion}) {
    if (fromVersion == kSaveSchemaVersion) return save;
    // 示例：if (fromVersion < 2) { ... }
    return save;
  }

  SaveV1 copy() => SaveV1.fromJson(toJson());

  static double _num(Map<String, dynamic> json, String key, String file) {
    final Object? v = json[key];
    if (v == null) return 0;
    if (v is num) {
      if (v.isNaN || v.isInfinite) {
        throw ContentException(file, '字段 $key 为 NaN/Infinity');
      }
      return v.toDouble();
    }
    throw ContentException(file, '字段 $key 应为数值，实际 ${v.runtimeType}');
  }

  static int _int(
    Map<String, dynamic> json,
    String key,
    String file, {
    int fallback = 0,
  }) {
    final Object? v = json[key];
    if (v == null) return fallback;
    if (v is int) return v;
    if (v is double && v == v.roundToDouble()) return v.toInt();
    throw ContentException(file, '字段 $key 应为整数，实际 ${v.runtimeType}');
  }

  static Map<String, int> _intMap(
    Map<String, dynamic> json,
    String key,
    String file,
  ) {
    final Object? v = json[key];
    if (v == null) return <String, int>{};
    if (v is! Map) throw ContentException(file, '字段 $key 应为对象');
    final Map<String, int> out = <String, int>{};
    v.forEach((Object? k, Object? value) {
      if (k is! String) throw ContentException(file, '字段 $key 的键必须为字符串');
      if (value is int && value >= 0) {
        out[k] = value;
      } else {
        throw ContentException(file, '字段 $key["$k"] 应为非负整数');
      }
    });
    return out;
  }

  static Map<String, List<double>> _placedMap(
    Map<String, dynamic> json,
    String key,
    String file,
  ) {
    final Object? v = json[key];
    if (v == null) return <String, List<double>>{};
    if (v is! Map) throw ContentException(file, '字段 $key 应为对象');
    final Map<String, List<double>> out = <String, List<double>>{};
    v.forEach((Object? k, Object? value) {
      if (k is! String || value is! List || value.length != 2) {
        throw ContentException(file, '字段 $key["$k"] 应为 [x, y]');
      }
      final double x = (value[0] as num).toDouble();
      final double y = (value[1] as num).toDouble();
      out[k] = <double>[x.clamp(0.0, 1.0), y.clamp(0.0, 1.0)];
    });
    return out;
  }

  static Set<String> _strSet(
    Map<String, dynamic> json,
    String key,
    String file,
  ) {
    final Object? v = json[key];
    if (v == null) return <String>{};
    if (v is! List) throw ContentException(file, '字段 $key 应为数组');
    final Set<String> out = <String>{};
    for (final Object? item in v) {
      if (item is! String) throw ContentException(file, '字段 $key 含非字符串元素');
      out.add(item);
    }
    return out;
  }
}
