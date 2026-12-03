/// 后期图标变体（P0，2026-12-03）。
///
/// 不动内容行、不改 schema：只由内容 id 的确定性哈希派生 0–3 档变体，
/// 让 era 9/10 的 building / singularity 在同族内也能读出不同轮廓。
/// 本文件不 import Flutter，测试与绘制层共用同一口径。
library;

import 'package:sim_core/sim_core.dart';

/// 返回 0–3 的实例变体；非后期两族恒为 0。
int identityVariant(String id, PortraitForm form) {
  if (form != PortraitForm.building && form != PortraitForm.singularity) return 0;
  return seedFromId(id) % 4;
}

/// 供 P0 验收去重的可见身份键：`form@variant | ornament | palette 首色`。
String effectiveVisualKey(String id, PortraitVisual v) {
  final int variant = identityVariant(id, v.form);
  final String palette = v.palette.isEmpty ? 'none' : v.palette.first.toRadixString(16);
  return '${v.form.name}@$variant|${v.ornament.name}|$palette';
}
