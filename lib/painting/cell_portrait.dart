/// CellPortrait：参数化矢量肖像。全部图元由程序绘制，零位图、零第三方美术。
///
/// 八层绘制顺序（UI 规格 §2，顺序固定，这是「质感」的来源）：
///   L1 底色实体 → L2 径向渐变 → L3 内膜高光 → L4 细胞器 → L5 装饰 → L6 外描边
///   → L7 外发光（仅高 LOD） → L8 呼吸（每帧叠加，不缓存）
///
/// 性能策略（§3 P1）：
///   - L1–L6 与 L7 分别录成 Picture，同参数组合只录一次，全局 LRU ≤200；
///   - 录制在「像素空间」而非单位空间，否则 1.5dp 描边会被缩放系数吃掉；
///   - 尺寸按 4px 量化作为缓存键，避免每个细微尺寸都生成一张 Picture。
library;

import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' show Picture, PictureRecorder;

import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

import 'identity_binding.dart';
import 'identity_kernels.dart';
import 'identity_parts.dart';
import 'identity_variant.dart';

/// LOD 档位（§3 P3）。
enum PortraitLod {
  /// 可见且尺寸充足：八层全开。
  high,

  /// 关闭 L7 外发光。
  medium,

  /// 再关闭 L4/L5，退化为「双色带渐变圆」。
  low,

  /// §3 P3 的最后一档：图元过密时退化为双色圆（实际阈值见 lodForCount）。
  /// 不录 Picture、不 clipPath、不画渐变，一次 drawOval + 一次小椭圆即可，
  /// 这是 500 图元能压进 16ms 的关键（全量 Picture 路径每图元约 2ms）。
  minimal,
}

/// §3 P3 的按数量降级策略。视口与 U4 探针共用同一份口径，
/// 避免「探针测的是一条路径、游戏跑的是另一条」。
///
/// 阈值比 §3 P3 原文的 120/200/260 更严：本机实测 51 图元 low 档 12.27ms、
/// 110 图元 low 档 39.41ms，按原文阈值会让主界面在时代 4 就掉到 23ms/帧。
/// 收紧后的档位在实测中全数落在 16ms 内（见 docs/u4-frame-time.md 修订记录）。
PortraitLod lodForCount(int visibleCount, [double depth = 1.0]) {
  if (visibleCount > 70) return PortraitLod.minimal;
  if (visibleCount > 30) return PortraitLod.low;
  if (visibleCount > 12) return PortraitLod.medium;
  return depth < 0.34 ? PortraitLod.low : PortraitLod.high;
}

class _Pic {
  const _Pic(this.body, this.glow);
  final Picture body;
  final Picture glow;
}

class _Key {
  const _Key(
    this.id,
    this.form,
    this.palette,
    this.organs,
    this.ornament,
    this.seed,
    this.sizeQ,
  );

  /// 内容 id：S 层绑定（kernel/parts）由 id 决定，缓存键必须带上它。
  final String id;
  final PortraitForm form;
  final List<int> palette;
  final List<OrganKind> organs;
  final Ornament ornament;
  final int seed;
  final int sizeQ;

  @override
  bool operator ==(Object other) =>
      other is _Key &&
      other.id == id &&
      other.form == form &&
      other.ornament == ornament &&
      other.seed == seed &&
      other.sizeQ == sizeQ &&
      _listEq(other.palette, palette) &&
      _listEq(other.organs, organs);

  @override
  int get hashCode => Object.hash(
    id,
    form,
    ornament,
    seed,
    sizeQ,
    Object.hashAll(palette),
    Object.hashAll(organs),
  );

  static bool _listEq<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// LRU 肖像缓存。静态层复用，动态层每帧叠加。
class PortraitCache {
  static const int capacity = 200;
  static final LinkedHashMap<_Key, _Pic> _lru = LinkedHashMap<_Key, _Pic>();

  /// 仅用于自检与调试。
  static int get size => _lru.length;

  static _Pic _obtain(_Key key, _Pic Function() build) {
    final _Pic? hit = _lru.remove(key);
    if (hit != null) {
      _lru[key] = hit; // 移到队尾 = 最近使用
      return hit;
    }
    final _Pic built = build();
    _lru[key] = built;
    while (_lru.length > capacity) {
      final _Key oldest = _lru.keys.first;
      _lru.remove(oldest)!.body.dispose();
    }
    return built;
  }

  static void clear() {
    for (final _Pic p in _lru.values) {
      p.body.dispose();
      p.glow.dispose();
    }
    _lru.clear();
  }
}

/// 绘制入口。所有视口与列表共用它，保证同一节点处处长相一致。
abstract final class PortraitPainter {
  /// 把 [visual] 画进 [box]。同一 visual + 同一 id 的组合跨帧稳定。
  static void paint(
    Canvas canvas,
    Rect box,
    PortraitVisual visual, {
    required String id,
    double time = 0,
    PortraitLod lod = PortraitLod.high,
    bool breathing = true,
  }) {
    if (box.isEmpty) return;

    // 呼吸：sin 使 scale 在 0.98–1.02 之间脉动（§2 L8）
    final double phase = (seedFromId(id) % 628) / 100.0;
    final double breath = breathing
        ? 1 + 0.02 * math.sin(time * 1.9 + phase)
        : 1.0;

    // P3 最后一档：**身份字形**（§5 硬要求，不得退回圆形）。
    // 平涂 fill + 1.2px stroke，无渐变、无 clip、无发光、无 MaskFilter；
    // 字形按 (kernel, sizeQ) 缓存 Path，命中率接近 100%，每图元两次 drawPath。
    if (lod == PortraitLod.minimal) {
      _paintGlyph(canvas, box, visual, id, breath);
      return;
    }

    final double sizeQ = ((math.min(box.width, box.height) / 4).round() * 4)
        .clamp(16, 256)
        .toDouble();

    canvas.save();
    canvas.translate(box.center.dx, box.center.dy);
    canvas.scale(sizeQ * breath / math.min(box.width, box.height));
    canvas.translate(-sizeQ / 2, -sizeQ / 2);

    final _Pic pic = PortraitCache._obtain(
      _Key(
        id,
        visual.form,
        visual.palette,
        visual.organs,
        visual.ornament,
        seedFromId(id),
        sizeQ.round(),
      ),
      () => _record(id, visual, seedFromId(id), sizeQ, lod),
    );

    if (lod == PortraitLod.high) canvas.drawPicture(pic.glow); // L7
    canvas.drawPicture(pic.body); // L1–L6
    canvas.restore();
  }

  // ------------------------------------------------------------------ 身份字形

  /// minimal 档的字形缓存：键 `kernel|sizeQ`，值是在像素空间里建好的 Path。
  ///
  /// 只缓存 Path、不缓存 Picture，是为了让配色仍能按物种微调
  /// （Picture 会把颜色烘死，604 个 id 的 tint 各不相同，缓存会爆）。
  static final Map<String, Path> _glyphs = <String, Path>{};

  /// minimal 档绘制。同一 (kernel, sizeQ) 只建一次路径。
  static void _paintGlyph(
    Canvas canvas,
    Rect box,
    PortraitVisual visual,
    String id,
    double breath,
  ) {
    final int seed = seedFromId(id);
    final double size = math.min(box.width, box.height);
    if (size <= 0) return;
    final int sizeQ = ((size / 4).round() * 4).clamp(16, 256);
    final String kernel = tupleFor(id, visual.form.name, visual.ornament.name, seed).kernel;
    final String key = '$kernel|$sizeQ';
    Path? path = _glyphs[key];
    if (path == null) {
      if (_glyphs.length > 640) _glyphs.clear(); // 理论上到不了，兜底防泄漏
      path = buildKernel(kernel, sizeQ.toDouble());
      _glyphs[key] = path;
    }
    final List<Color> pal = tintedPalette(visual.palette, seed);
    final Color ink = pal[0];
    final Color edge = Color.lerp(ink, const Color(0xFF000000), 0.45)!;
    canvas.save();
    canvas.translate(box.center.dx, box.center.dy);
    canvas.scale(sizeQ * breath / size);
    canvas.translate(-sizeQ / 2, -sizeQ / 2);
    canvas.drawPath(path, Paint()..color = ink);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = edge,
    );
    canvas.restore();
  }

  // ------------------------------------------------------------------ 剪影

  /// 剪影路径：只有 K 层（kernel/骨架），不含细胞器与装饰。
  ///
  /// identity 审计（`tools/silhouette_audit.py`）要的就是这一层——它决定
  /// 「一眼能不能认出这是哪个物种」，而细胞器与配色不参与判别（§6.3）。
  /// 现阶段 kernel 仍由 `_shapePath` 提供，K 库落地后在此处按 kernel 选取。
  static Path silhouettePath(
    PortraitVisual visual,
    String id,
    double size,
  ) {
    final _Recorder r =
        _Recorder(size, visual, seedFromId(id), PortraitLod.high, id);
    return r.kernelPath;
  }

  /// 平涂剪影：单次 fill + 单次 stroke，无渐变、无 clip、无发光、无 MaskFilter。
  ///
  /// 三个用途：① identity 审计的取证页；② §3.5 要求的 minimal 档「身份字形」；
  /// ③ 让审计能看见 P 层——族内可分（A2）本来就依赖部件，只画 kernel 测不到。
  static void paintSilhouette(
    Canvas canvas,
    Rect box,
    PortraitVisual visual, {
    required String id,
    Color? ink,
    Color? edge,
    double strokeWidth = 1.2,
    bool withParts = true,
  }) {
    if (box.isEmpty) return;
    final double size = math.min(box.width, box.height);
    if (size <= 0) return;
    final _Recorder r =
        _Recorder(size, visual, seedFromId(id), PortraitLod.high, id);
    final Path path = r.kernelPath;
    canvas.save();
    canvas.translate(box.center.dx - size / 2, box.center.dy - size / 2);
    canvas.drawPath(path, Paint()..color = ink ?? r.main);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeJoin = StrokeJoin.round
        ..color = edge ?? r.strokeColor,
    );
    if (withParts) r.paintFlatParts(canvas);
    canvas.restore();
  }

  // ------------------------------------------------------------------ 录制

  static _Pic _record(
    String id,
    PortraitVisual v,
    int seed,
    double size,
    PortraitLod lod,
  ) {
    final _Recorder r = _Recorder(size, v, seed, lod, id);

    final PictureRecorder bodyRec = PictureRecorder();
    r.paintBody(Canvas(bodyRec));
    final Picture body = bodyRec.endRecording();

    final PictureRecorder glowRec = PictureRecorder();
    r.paintGlow(Canvas(glowRec));
    final Picture glow = glowRec.endRecording();

    return _Pic(body, glow);
  }
}

/// 单张肖像的绘制逻辑，坐标空间为 [0, size] × [0, size]。
class _Recorder {
  _Recorder(this.size, this.v, this.seed, this.lod, this.id);

  final String id;
  final double size;
  final PortraitVisual v;
  final int seed;
  final PortraitLod lod;

  Color get main => _tinted[0];
  Color get dark => _tinted.length > 1 ? _tinted[1] : _tinted[0];
  Color get accent => _tinted.length > 2 ? _tinted[2] : _tinted.first;

  /// 物种配色微调（v1.1「去单调绿」），实现见文件末尾 [tintedPalette]。
  late final List<Color> _tinted = tintedPalette(v.palette, seed);

  /// 主色降饱和，用于 L6 描边（§2 L6）。
  Color get strokeColor {
    final HSVColor hsv = HSVColor.fromColor(main);
    return hsv
        .withSaturation((hsv.saturation * 0.7).clamp(0.0, 1.0))
        .withValue((hsv.value * 0.75).clamp(0.0, 1.0))
        .toColor();
  }

  void paintBody(Canvas canvas) {
    final Path shape = _shapePath();

    // L1 底色实体
    canvas.drawPath(shape, Paint()..color = main);

    // L2 径向渐变 + L3 内膜高光 + L4 细胞器共用同一个 clip（§6.6：clipPath ≤2）
    final Rect bounds = shape.getBounds();
    canvas.save();
    canvas.clipPath(shape);

    // L2 径向渐变：中心亮、边缘暗，模拟体积
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          radius: 0.95,
          colors: <Color>[
            Colors.white.withValues(alpha: 0.20),
            main.withValues(alpha: 0.0),
            dark.withValues(alpha: 0.55),
          ],
          stops: const <double>[0.0, 0.45, 1.0],
        ).createShader(bounds),
    );
    // L3 内膜高光：上半部浅色弧带
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size * 0.5, size * 0.34),
        width: bounds.width * 0.86,
        height: bounds.height * 0.42,
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.10),
    );
    canvas.drawArc(
      Rect.fromCenter(
        center: Offset(size * 0.5, size * 0.52),
        width: bounds.width * 0.92,
        height: bounds.height * 0.92,
      ),
      math.pi * 1.15,
      math.pi * 0.55,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = size * 0.035
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.22),
    );
    // L4 细胞器：low 档保 1 个（§5 的 LOD 身份表），medium/high 全画
    final List<OrganKind> organs =
        lod == PortraitLod.low ? v.organs.take(1).toList() : v.organs;
    for (final OrganKind organ in organs) {
      _paintOrgan(canvas, organ, bounds);
    }
    canvas.restore();

    // L5 部件（P 层）。低 LOD 关闭；medium 只留 1 个（§5 的 LOD 身份表）。
    if (lod == PortraitLod.high) {
      _paintParts(canvas, shape, max: 3);
    } else if (lod == PortraitLod.medium) {
      _paintParts(canvas, shape, max: 1);
    }

    // L6 外描边 → v1.3 强化为「双层细胞膜」：外圈亮边（膜外缘）+ 内圈暗边（膜内缘），
    // 让「膜」这个结构一眼可见（用户反馈：细胞看不出「膜包细胞质」的构造逻辑）。
    // 早先只有 1.5px 单层描边，在暗色背景上几乎消失。
    final double membraneW = math.max(1.2, size * 0.012);
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = membraneW * 2.4
        ..strokeJoin = StrokeJoin.round
        ..color = Colors.white.withValues(alpha: 0.35), // 膜外缘：亮，模拟磷脂双层的高光
    );
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = membraneW
        ..strokeJoin = StrokeJoin.round
        ..color = strokeColor, // 膜内缘：主体降饱和色
    );
  }

  /// L7 外发光：blur 烘进 Picture，避免每帧重建模糊。
  void paintGlow(Canvas canvas) {
    final Path shape = _shapePath();
    canvas.drawPath(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0)
        ..color = main.withValues(alpha: 0.30),
    );
    canvas.drawPath(
      shape,
      Paint()
        ..color = main.withValues(alpha: 0.06)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0),
    );
  }

  // ------------------------------------------------------------------ 形体

  /// K 层（kernel）路径。剪影审计与 minimal 档共用同一份几何，
  /// 保证「远景看到的形状」与「近景看到的形状」同属一个 archetype（§5）。
  Path get kernelPath => _shapePath();

  /// 骨架路径：由 K 层子核库提供（见 `lib/painting/identity_kernels.dart`）。
  ///
  /// §9 反模式：不再用 `seed % n` 决定「长成什么样」再整体缩放旋转当差异化。
  /// 子核按 seed 选取只决定**用哪个 archetype**，同一子核跨实例完全一致；
  /// 实例级差异交给 S 层的 parts（§3.4），而不是给同一模具做缩放。
  Path _shapePath() {
    final SlotTuple t = _tuple();
    Path p = buildKernel(t.kernel, size);
    // P0：era 9/10 的 building / singularity 由 id 哈希取 0–3 档附加轮廓，
    // 只加正交矩形/小圆，不换 archetype、不动内容行。
    final int variant = identityVariant(id, v.form);
    if (variant != 0) p = _applyLateEraVariant(p, v.form, variant, size);
    if (t.tilt != 0) {
      // 姿态角只表达 tilt（§3.4：不承担辨识），绕中心旋转
      final double c = size / 2;
      p = p.transform((Matrix4.identity()
            ..translateByDouble(c, c, 0, 1)
            ..rotateZ(t.tilt)
            ..translateByDouble(-c, -c, 0, 1))
          .storage);
    }
    return p;
  }

  /// 后期两族的附加轮廓：只做 3 档，保持族签名不变。
  /// building 仍全是直边（§4 直线占比），singularity 孔洞数仍为 1。
  static Path _applyLateEraVariant(
    Path base,
    PortraitForm form,
    int variant,
    double s,
  ) {
    final Path p = Path()
      ..fillType = base.fillType
      ..addPath(base, Offset.zero);
    if (form == PortraitForm.building) {
      switch (variant) {
        case 1: // 侧翼扶壁
          p
            ..addRect(Rect.fromLTWH(0.08 * s, 0.62 * s, 0.10 * s, 0.22 * s))
            ..addRect(Rect.fromLTWH(0.82 * s, 0.62 * s, 0.10 * s, 0.22 * s));
          break;
        case 2: // 中央尖塔
          p.addRect(Rect.fromLTWH(0.46 * s, 0.08 * s, 0.08 * s, 0.18 * s));
          break;
        case 3: // 横梁
          p.addRect(Rect.fromLTWH(0.08 * s, 0.30 * s, 0.84 * s, 0.06 * s));
          break;
      }
      return p;
    }
    if (form == PortraitForm.singularity) {
      // 不能往 evenOdd 盘面里加子路径：会多挖出洞（A1b 孔洞数 1→3 FAIL）。
      // 改为绕中心做确定性缩放，孔数恒为 1，轮廓仍随 id 分档。
      final double sx = variant == 1 ? 0.82 : (variant == 3 ? 1.06 : 1.0);
      final double sy = variant == 2 ? 0.82 : 1.0;
      if (sx != 1.0 || sy != 1.0) {
        final double c = s / 2;
        return p.transform((Matrix4.identity()
              ..translateByDouble(c, c, 0, 1)
              ..scaleByDouble(sx, sy, 1, 1)
              ..translateByDouble(-c, -c, 0, 1))
            .storage);
      }
    }
    return p;
  }

  /// 该实体的 S 层绑定（显式表优先，未命中走确定性回退）。
  SlotTuple _tuple() =>
      tupleFor(id, v.form.name, v.ornament.name, seed);

  // ------------------------------------------------------------------ 细胞器

  void _paintOrgan(Canvas canvas, OrganKind organ, Rect b) {
    switch (organ) {
      case OrganKind.nucleus:
        final Offset c = Offset(
          b.center.dx + size * 0.02,
          b.center.dy - size * 0.02,
        );
        final double r = size * 0.135;
        canvas.drawCircle(
          c,
          r,
          Paint()
            ..color = Color.lerp(dark, accent, 0.35)!.withValues(alpha: 0.95),
        );
        canvas.drawCircle(
          c,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = dark.withValues(alpha: 0.9),
        );
        canvas.drawCircle(
          c.translate(-r * 0.3, -r * 0.3),
          r * 0.3,
          Paint()..color = Colors.white.withValues(alpha: 0.25),
        );

      case OrganKind.mito:
        // 胶囊 + 内褶线
        final Rect r = Rect.fromCenter(
          center: Offset(b.center.dx - size * 0.16, b.center.dy + size * 0.12),
          width: size * 0.20,
          height: size * 0.10,
        );
        canvas.save();
        canvas.translate(r.center.dx, r.center.dy);
        canvas.rotate(-0.42);
        final RRect capsule = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: r.width,
            height: r.height,
          ),
          Radius.circular(r.height / 2),
        );
        canvas.drawRRect(
          capsule,
          Paint()
            ..color = Color.lerp(
              accent,
              Colors.white,
              0.25,
            )!.withValues(alpha: 0.75),
        );
        final Paint fold = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..color = dark.withValues(alpha: 0.55);
        for (int i = -2; i <= 2; i++) {
          final double x = i * r.width * 0.14;
          canvas.drawLine(
            Offset(x, -r.height * 0.32),
            Offset(x + r.width * 0.05, r.height * 0.32),
            fold,
          );
        }
        canvas.restore();

      case OrganKind.vacuole:
        canvas.drawCircle(
          Offset(b.center.dx + size * 0.14, b.center.dy + size * 0.14),
          size * 0.10,
          Paint()..color = Colors.white.withValues(alpha: 0.14),
        );

      case OrganKind.ribosome:
        final Paint dot = Paint()..color = Colors.white.withValues(alpha: 0.5);
        for (int i = 0; i < 7; i++) {
          final double a = i * 2.399; // 黄金角散布，避免网格感
          final double rr = size * (0.10 + 0.14 * (i / 7));
          canvas.drawCircle(
            Offset(
              b.center.dx + math.cos(a) * rr,
              b.center.dy + math.sin(a) * rr,
            ),
            1.4,
            dot,
          );
        }
    }
  }

  // ------------------------------------------------------------------ 部件

  /// 把 P 层部件画到**锚点**上（§3.2）。绝不以包围盒中心为圆心绕一圈——
  /// v1.13 之前的旧实现正是这么画纤毛的，于是鱼长出环绕全身的纤毛。
  void _paintParts(Canvas canvas, Path shape, {required int max}) {
    final SlotTuple tup = _tuple();
    final Set<String> blocked = kKernelBlocks[tup.kernel] ?? const <String>{};
    final List<String> parts = <String>[
      for (final String p in tup.parts)
        if (!blocked.contains(p)) p,
    ];
    if (parts.isEmpty) return;
    final Map<String, Offset> at = _anchorMap();
    final Offset center = Offset(size / 2, size / 2);
    int drawn = 0;
    for (final String name in parts) {
      if (drawn >= max) break;
      final PartPainter? fn = kParts[name];
      if (fn == null) continue;
      final List<String> slots = kPartAnchors[name] ?? const <String>['center'];
      // 壳必须贴着本体画：固定半径会在只占半个框的动物身上变成光环（见 _shellAround）
      if (name == 'shell') {
        _shellAround(canvas, shape.getBounds(), main);
        drawn++;
        continue;
      }
      if (slots.length == 1 && slots.first == 'rim') {
        final int count = kRimCount[name] ?? 1;
        // 只挂一个的（出芽、孢子帽）按 seed 选方位：同一 id 恒定，不同 id 不同方位
        final double base = count == 1 ? (seed % 628) / 100.0 : 0.0;
        for (int i = 0; i < count; i++) {
          final double th = base + i / count * math.pi * 2;
          fn(canvas, rimAnchor(shape, center, th), size, main);
        }
      } else {
        for (final String s in slots) {
          final Offset? p = at[s];
          if (p != null) fn(canvas, p, size, main);
        }
      }
      drawn++;
    }
  }

  /// 平涂版部件，给剪影取证用（同一套锚点与部件，只是不叠渐变）。
  void paintFlatParts(Canvas canvas) =>
      _paintParts(canvas, _shapePath(), max: 3);

  /// 壳：沿 kernel **实际包围盒**画的两道偏心弧。
  ///
  /// 早先按固定半径 `0.40 * size` 画，只占半个框的脊椎动物身上，
  /// 弧就落在轮廓外面，远看像套了个光环（`zoom-tetrapod.png` 里约 1/4 的四足类）。
  /// 改成跟随包围盒的长边，微生物与动物的观感才一致。
  void _shellAround(Canvas canvas, Rect b, Color tone) {
    final double r = math.max(b.width, b.height) * 0.56;
    final Offset c = b.center + Offset(-size * 0.01, -size * 0.02);
    for (final double k in <double>[1.0, 0.92]) {
      canvas.drawArc(
        Rect.fromCenter(center: c, width: r * 2 * k, height: r * 1.74 * k),
        math.pi * 0.78,
        math.pi * 1.10,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, size * 0.026)
          ..color = tone.withValues(alpha: 0.82),
      );
    }
  }

  /// 具名锚点 -> 像素坐标。表里查不到的锚点**不回落**到中心：
  /// 回落等于把「挂在解剖位」悄悄退回「绕中心一圈」。
  ///
  /// 表里的坐标是「在整个 1×1 框里的相对位置」，但子核往往只占框的一部分
  /// （塔只到 0.22–0.76），直接乘边长会让部件飘在轮廓外。所以按**该子核实际的
  /// 包围盒**把锚点映射进去：位置语义不变（roof 仍是"高度的 18% 处"），
  /// 但一定贴着本体。
  Map<String, Offset> _anchorMap() {
    final Rect b = _shapePath().getBounds();
    Offset snap(Offset o) => Offset(
          b.left + o.dx * b.width,
          b.top + o.dy * b.height,
        );
    final Map<String, Offset> out = <String, Offset>{'center': b.center};
    (kAnchors[v.form.name] ?? const <String, Offset>{}).forEach(
      (String k, Offset o) => out[k] = snap(o),
    );
    // 子核专属锚点覆盖族级：轮子的 facade 在孔里、龟的头在壳前缘，
    // 这些位置按族级比例算不出来（见 kKernelAnchors 的注释）。
    final String kernel = _tuple().kernel;
    (kKernelAnchors[kernel] ?? const <String, Offset>{}).forEach(
      (String k, Offset o) => out[k] = snap(o),
    );
    return out;
  }
}

/// 列表里用的固定尺寸肖像。视口内请直接用 [PortraitPainter.paint]，避免 Widget 爆炸。
class CellPortrait extends StatelessWidget {
  const CellPortrait({
    super.key,
    required this.id,
    required this.visual,
    this.size = 64,
    this.time = 0,
    this.lod = PortraitLod.high,
    this.highlight = false,
  });

  final String id;
  final PortraitVisual visual;
  final double size;
  final double time;
  final PortraitLod lod;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _WidgetPainter(
            id: id,
            visual: visual,
            time: time,
            lod: lod,
            highlight: highlight,
          ),
        ),
      ),
    );
  }
}

class _WidgetPainter extends CustomPainter {
  const _WidgetPainter({
    required this.id,
    required this.visual,
    required this.time,
    required this.lod,
    required this.highlight,
  });

  final String id;
  final PortraitVisual visual;
  final double time;
  final PortraitLod lod;
  final bool highlight;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect box = Offset.zero & size;
    if (highlight) {
      canvas.drawCircle(
        box.center,
        size.width * 0.48,
        Paint()..color = Color(visual.palette.first).withValues(alpha: 0.10),
      );
    }
    PortraitPainter.paint(canvas, box, visual, id: id, time: time, lod: lod);
  }

  @override
  bool shouldRepaint(covariant _WidgetPainter old) =>
      old.time != time ||
      old.id != id ||
      old.lod != lod ||
      old.highlight != highlight ||
      old.visual != visual;
}

/// 按物种 id 派生出的确定性配色微调（v1.1「去单调绿」）。
///
/// 内容表里 167 个生成器只有 10 组 palette —— **每个时代共用一组**，
/// 于是同一屏的十几二十个图元颜色完全一样，玩家反馈"整片都是绿的"。
/// 这里按 [seed]（由 id 派生，跨平台稳定）做微调，幅度刻意收窄，
/// 保证时代色系仍认得出：
///   - 色相 ±26°：青绿 → 黄绿 / 偏蓝，还在同一家族；
///   - 饱和度 ×0.82–1.18：有的更淡，有的更浓；
///   - 明度 ±0.05：制造前后层次。
///
/// 很暗的颜色（明度 < 0.20，例如 `#131A21` 那种内阴影）与近灰（饱和度 < 0.05）
/// **原样返回**：它们承担"体积感"，一改整张肖像就发灰。
List<Color> tintedPalette(List<int> base, int seed) {
  if (base.isEmpty) return const <Color>[Color(0xFF3FBFA0)];
  final double hueShift = ((seed % 53) - 26).toDouble();
  final double satMul = 0.82 + ((seed ~/ 53) % 37) / 100.0;
  final double lightShift = (((seed ~/ 1957) % 11) - 5) / 100.0;
  return <Color>[
    for (final int argb in base) _tintOne(argb, hueShift, satMul, lightShift),
  ];
}

Color _tintOne(
    int argb, double hueShift, double satMul, double lightShift) {
  final Color c = Color(argb);
  final HSVColor hsv = HSVColor.fromColor(c);
  if (hsv.value < 0.20 || hsv.saturation < 0.05) return c;
  return hsv
      .withHue((hsv.hue + hueShift) % 360)
      .withSaturation((hsv.saturation * satMul).clamp(0.0, 1.0))
      .withValue((hsv.value + lightShift).clamp(0.0, 1.0))
      .toColor();
}
