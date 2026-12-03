/// P 层（Parts）部件库 —— `docs/PROMPT-IDENTITY-2D.md` §3.3。
///
/// 三条硬规则：
///   1. 部件是**具名语义构件**（鳍、耳、雉堞、拱券），不是随机凸起；
///   2. 每个部件 ≤8 个路径操作，画在**锚点**上（§3.2 的 A 层），
///      绝不以包围盒中心为圆心绕一圈——旧实现正是这么画纤毛的，
///      于是鱼会长出环绕全身的纤毛、建筑的天线绕成一圈；
///   3. 同一部件不得同时作为两个族的「独占部件」。独占关系见 [kExclusivePart]。
///
/// 朝向约定：部件只拿到锚点与边长，身体中心恒为 `Offset(s/2, s/2)`；
/// 需要「朝外」的部件（尾鳍、鞭毛、耳）自己算 `outward = anchor - center`。
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 画一个部件。`anchor` 已是像素坐标，`scale` 是肖像边长，`tone` 是当前主色。
typedef PartPainter = void Function(
  Canvas canvas,
  Offset anchor,
  double scale,
  Color tone,
);

// --------------------------------------------------------------------- 工具

Offset _center(double s) => Offset(s / 2, s / 2);

Offset _outward(Offset anchor, double s) {
  final Offset d = anchor - _center(s);
  final double len = d.distance;
  return len < 1e-6 ? const Offset(0, -1) : d / len;
}

Paint _fill(Color c, double alpha) =>
    Paint()..color = c.withValues(alpha: alpha);

Paint _line(Color c, double w, double alpha) => Paint()
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..color = c.withValues(alpha: alpha);

/// 从锚点朝 [dir] 画一条带宽度的锥形肢体（4 个操作）。
Path _limb(Offset a, Offset dir, double len, double w0, double w1) {
  final Offset n = Offset(-dir.dy, dir.dx);
  final Offset b = a + dir * len;
  return Path()
    ..moveTo(a.dx + n.dx * w0, a.dy + n.dy * w0)
    ..lineTo(b.dx + n.dx * w1, b.dy + n.dy * w1)
    ..lineTo(b.dx - n.dx * w1, b.dy - n.dy * w1)
    ..lineTo(a.dx - n.dx * w0, a.dy - n.dy * w0)
    ..close();
}

// ------------------------------------------------------------------ 注册表

/// S 层实例绑定（§3.4）：一个内容 id 对应哪个子核 + 哪几个部件 + 姿态角。
///
/// `tilt` 只表达姿态（-0.12..0.12 rad），**不承担辨识**——真正区分靠 kernel/parts。
class SlotTuple {
  const SlotTuple(this.kernel, {this.parts = const <String>[], this.tilt = 0});

  final String kernel;
  final List<String> parts;
  final double tilt;
}

/// 部件名 -> 画法。名字只用 §3.3 词表里的通用工程/生物词。
final Map<String, PartPainter> kParts = <String, PartPainter>{
  // ---------------------------------------------------------------- 生物向
  /// 鞭毛：从极部/尾端甩出的波状丝（3 条）
  'flagellum': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    final Offset n = Offset(-d.dy, d.dx);
    for (int i = -1; i <= 1; i++) {
      final Offset o = a + n * (i * s * 0.035);
      c.drawPath(
        Path()
          ..moveTo(o.dx, o.dy)
          ..cubicTo(
            o.dx + d.dx * s * 0.10 + n.dx * s * 0.06,
            o.dy + d.dy * s * 0.10 + n.dy * s * 0.06,
            o.dx + d.dx * s * 0.18 - n.dx * s * 0.06,
            o.dy + d.dy * s * 0.18 - n.dy * s * 0.06,
            o.dx + d.dx * s * 0.26,
            o.dy + d.dy * s * 0.26,
          ),
        _line(t, math.max(0.9, s * 0.022), 0.85),
      );
    }
  },

  /// 纤毛：锚点处的一簇短须（3 根）
  'cilium': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    final Offset n = Offset(-d.dy, d.dx);
    for (int i = -1; i <= 1; i++) {
      c.drawLine(
        a,
        a + d * (s * 0.09) + n * (i * s * 0.035),
        _line(t, math.max(0.8, s * 0.018), 0.8),
      );
    }
  },

  /// 棘：背侧的三角刺
  'spike': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    final Offset n = Offset(-d.dy, d.dx);
    c.drawPath(
      Path()
        ..moveTo(a.dx + n.dx * s * 0.05, a.dy + n.dy * s * 0.05)
        ..lineTo(a.dx + d.dx * s * 0.16, a.dy + d.dy * s * 0.16)
        ..lineTo(a.dx - n.dx * s * 0.05, a.dy - n.dy * s * 0.05)
        ..close(),
      _fill(t, 0.9),
    );
  },

  /// 壳：包住 kernel 的偏心双弧（锚点取中心）
  'shell': (Canvas c, Offset a, double s, Color t) {
    for (final double f in <double>[0.40, 0.45]) {
      c.drawArc(
        Rect.fromCenter(
          center: a + Offset(-s * 0.02, -s * 0.03),
          width: s * f * 2,
          height: s * f * 1.85,
        ),
        math.pi * 0.80,
        math.pi * 1.05,
        false,
        _line(t, math.max(1.0, s * 0.028), 0.85),
      );
    }
  },

  /// 触角：两根带端球的细杆
  'antenna': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    for (final double side in <double>[-1, 1]) {
      final Offset tip = a + Offset(side * s * 0.10, -s * 0.16);
      c.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(
            a.dx + side * s * 0.13,
            a.dy - s * 0.06,
            tip.dx,
            tip.dy,
          ),
        _line(t, math.max(0.9, s * 0.022), 0.9),
      );
      c.drawCircle(tip, math.max(1.0, s * 0.022), _fill(t, 0.95));
    }
    // 触摸 d 只为表明"朝外"契约，避免 analyzer 报未使用
    assert(d.distance >= 0);
  },

  /// 背鳍
  'fin-dorsal': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx - s * 0.10, a.dy)
        ..quadraticBezierTo(a.dx, a.dy - s * 0.16, a.dx + s * 0.11, a.dy)
        ..close(),
      _fill(t, 0.88),
    );
  },

  /// 尾鳍：新月形
  'fin-tail': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    final Offset n = Offset(-d.dy, d.dx);
    c.drawPath(
      Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(a.dx + d.dx * s * 0.14 + n.dx * s * 0.14,
            a.dy + d.dy * s * 0.14 + n.dy * s * 0.14)
        ..quadraticBezierTo(a.dx + d.dx * s * 0.04, a.dy + d.dy * s * 0.04,
            a.dx + d.dx * s * 0.14 - n.dx * s * 0.14,
            a.dy + d.dy * s * 0.14 - n.dy * s * 0.14)
        ..close(),
      _fill(t, 0.9),
    );
  },

  /// 柱状触地腿（四足承重）
  'leg-pillar': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      _limb(a, const Offset(0, 1), s * 0.20, s * 0.030, s * 0.024),
      _fill(t, 0.92),
    );
  },

  /// 趾行腿：一节腿 + 一个脚掌
  'leg-digitigrade': (Canvas c, Offset a, double s, Color t) {
    final Offset foot = a + Offset(s * 0.03, s * 0.19);
    c
      ..drawPath(_limb(a, const Offset(0, 1), s * 0.18, s * 0.028, s * 0.020),
          _fill(t, 0.92))
      ..drawOval(
        Rect.fromCenter(center: foot, width: s * 0.10, height: s * 0.045),
        _fill(t, 0.92),
      );
  },

  /// 颈：从肩到头的一段锥形
  'neck': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      _limb(a, const Offset(0.25, -1), s * 0.22, s * 0.075, s * 0.045),
      _fill(t, 0.95),
    );
  },

  /// 头冠：向后掠的楔形
  'skull-crest': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(a.dx - s * 0.14, a.dy - s * 0.10,
            a.dx - s * 0.20, a.dy - s * 0.01)
        ..quadraticBezierTo(a.dx - s * 0.10, a.dy + s * 0.04, a.dx, a.dy)
        ..close(),
      _fill(t, 0.88),
    );
  },

  /// 颈盾：头后展开的扇形（角龙）
  'frill': (Canvas c, Offset a, double s, Color t) {
    final Rect r = Rect.fromCircle(center: a + Offset(-s * 0.05, 0), radius: s * 0.22);
    final Path p = Path()..moveTo(a.dx, a.dy);
    for (int i = 0; i <= 5; i++) {
      final double ang = math.pi * (0.62 + 0.22 * i);
      p.lineTo(a.dx - s * 0.05 + math.cos(ang) * s * 0.22,
          a.dy + math.sin(ang) * s * 0.22);
    }
    p.close();
    c.drawPath(p, _fill(t, 0.85));
    for (int i = 0; i <= 4; i++) {
      final double ang = math.pi * (0.64 + 0.22 * i);
      c.drawLine(
        a,
        a + Offset(math.cos(ang) * s * 0.20, math.sin(ang) * s * 0.20),
        _line(t, math.max(0.7, s * 0.012), 0.35),
      );
    }
    assert(r.width > 0);
  },

  /// 骨板：背侧的菱形（剑龙）
  'plate': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx, a.dy - s * 0.15)
        ..lineTo(a.dx + s * 0.06, a.dy)
        ..lineTo(a.dx, a.dy + s * 0.05)
        ..lineTo(a.dx - s * 0.06, a.dy)
        ..close(),
      _fill(t, 0.9),
    );
  },

  /// 耳廓
  'ear': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx - s * 0.035, a.dy + s * 0.02)
        ..quadraticBezierTo(a.dx - s * 0.02, a.dy - s * 0.10,
            a.dx + s * 0.035, a.dy - s * 0.02)
        ..quadraticBezierTo(a.dx + s * 0.02, a.dy + s * 0.03,
            a.dx - s * 0.035, a.dy + s * 0.02)
        ..close(),
      _fill(t, 0.9),
    );
  },

  /// 角
  'horn': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx - s * 0.03, a.dy)
        ..quadraticBezierTo(a.dx, a.dy - s * 0.13, a.dx + s * 0.02, a.dy - s * 0.16)
        ..quadraticBezierTo(a.dx + s * 0.03, a.dy - s * 0.08, a.dx + s * 0.03, a.dy)
        ..close(),
      _fill(t, 0.9),
    );
  },

  /// 尾锤（甲龙）
  'tail-club': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    c.drawCircle(a + d * (s * 0.045), s * 0.075, _fill(t, 0.92));
  },

  /// 翼膜
  'wing-membrane': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    final Offset n = Offset(-d.dy, d.dx);
    c.drawPath(
      Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(a.dx + d.dx * s * 0.10 + n.dx * s * 0.16,
            a.dy + d.dy * s * 0.10 + n.dy * s * 0.16,
            a.dx + d.dx * s * 0.24, a.dy + d.dy * s * 0.24)
        ..quadraticBezierTo(a.dx + d.dx * s * 0.10 - n.dx * s * 0.14,
            a.dy + d.dy * s * 0.10 - n.dy * s * 0.14, a.dx, a.dy)
        ..close(),
      _fill(t, 0.75),
    );
  },

  /// 过膝长臂
  'arm-long': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    c
      ..drawPath(_limb(a, Offset(d.dx * 0.6, 1), s * 0.34, s * 0.030, s * 0.018),
          _fill(t, 0.92))
      ..drawCircle(a + Offset(d.dx * 0.2, s * 0.34), s * 0.026, _fill(t, 0.92));
  },

  /// 分裂中隔
  'septum': (Canvas c, Offset a, double s, Color t) {
    c.drawLine(
      a + Offset(0, -s * 0.16),
      a + Offset(0, s * 0.16),
      _line(t, math.max(0.9, s * 0.02), 0.55),
    );
  },

  /// 出芽
  'bud': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    c.drawCircle(a + d * (s * 0.05), s * 0.065, _fill(t, 0.9));
  },

  /// 孢子囊帽
  'spore-cap': (Canvas c, Offset a, double s, Color t) {
    c.drawArc(
      Rect.fromCenter(center: a, width: s * 0.16, height: s * 0.14),
      math.pi,
      math.pi,
      true,
      _fill(t, 0.9),
    );
  },

  /// 周生菌毛
  'pili': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    final Offset n = Offset(-d.dy, d.dx);
    for (int i = -2; i <= 2; i++) {
      final Offset o = a + n * (i * s * 0.035);
      c.drawLine(o, o + d * (s * 0.055), _line(t, math.max(0.7, s * 0.014), 0.7));
    }
  },

  // ---------------------------------------------------------------- 结构向
  /// 雉堞：城垛
  'crenel': (Canvas c, Offset a, double s, Color t) {
    for (int i = 0; i < 4; i++) {
      c.drawRect(
        Rect.fromLTWH(a.dx - s * 0.16 + i * s * 0.09, a.dy - s * 0.055,
            s * 0.05, s * 0.055),
        _fill(t, 0.92),
      );
    }
  },

  /// 门洞
  'gate': (Canvas c, Offset a, double s, Color t) {
    final Path p = Path()
      ..moveTo(a.dx - s * 0.06, a.dy + s * 0.10)
      ..lineTo(a.dx - s * 0.06, a.dy)
      ..arcToPoint(Offset(a.dx + s * 0.06, a.dy),
          radius: Radius.circular(s * 0.06), clockwise: false)
      ..lineTo(a.dx + s * 0.06, a.dy + s * 0.10)
      ..close();
    c.drawPath(p, _fill(t, 0.55));
  },

  /// 拱券
  'arch-span': (Canvas c, Offset a, double s, Color t) {
    c.drawArc(
      Rect.fromCenter(center: a, width: s * 0.24, height: s * 0.24),
      math.pi,
      math.pi,
      false,
      _line(t, math.max(1.2, s * 0.035), 0.9),
    );
  },

  /// 穹顶
  'dome': (Canvas c, Offset a, double s, Color t) {
    c.drawArc(
      Rect.fromCenter(center: a, width: s * 0.22, height: s * 0.22),
      math.pi,
      math.pi,
      true,
      _fill(t, 0.9),
    );
  },

  /// 山墙
  'gable': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx - s * 0.13, a.dy)
        ..lineTo(a.dx, a.dy - s * 0.11)
        ..lineTo(a.dx + s * 0.13, a.dy)
        ..close(),
      _fill(t, 0.9),
    );
  },

  /// 烟囱
  'chimney': (Canvas c, Offset a, double s, Color t) {
    c.drawRect(
      Rect.fromLTWH(a.dx + s * 0.02, a.dy - s * 0.16, s * 0.045, s * 0.16),
      _fill(t, 0.9),
    );
  },

  /// 桅杆
  'mast': (Canvas c, Offset a, double s, Color t) {
    c
      ..drawRect(
        Rect.fromLTWH(a.dx - s * 0.012, a.dy - s * 0.24, s * 0.024, s * 0.24),
        _fill(t, 0.92),
      )
      ..drawRect(
        Rect.fromLTWH(a.dx - s * 0.06, a.dy - s * 0.18, s * 0.12, s * 0.014),
        _fill(t, 0.9),
      );
  },

  /// 斜撑
  'spar': (Canvas c, Offset a, double s, Color t) {
    final Offset d = _outward(a, s);
    c.drawLine(
      a,
      a + Offset(-d.dx * s * 0.06, s * 0.14),
      _line(t, math.max(1.0, s * 0.022), 0.9),
    );
  },

  /// 旗帜
  'banner': (Canvas c, Offset a, double s, Color t) {
    c.drawRect(
      Rect.fromLTWH(a.dx, a.dy - s * 0.14, s * 0.10, s * 0.07),
      _fill(t, 0.85),
    );
  },

  /// 齿轮
  'gear': (Canvas c, Offset a, double s, Color t) {
    final Path p = Path();
    const int n = 8;
    for (int i = 0; i < n; i++) {
      final double a0 = i / n * math.pi * 2;
      final double r = i.isEven ? s * 0.085 : s * 0.062;
      final Offset pt = a + Offset(math.cos(a0) * r, math.sin(a0) * r);
      if (i == 0) {
        p.moveTo(pt.dx, pt.dy);
      } else {
        p.lineTo(pt.dx, pt.dy);
      }
    }
    p.close();
    c.drawPath(p, _fill(t, 0.9));
  },

  /// 辐条
  'spoke': (Canvas c, Offset a, double s, Color t) {
    for (int i = 0; i < 4; i++) {
      final double ang = i / 4 * math.pi;
      c.drawLine(
        a - Offset(math.cos(ang) * s * 0.08, math.sin(ang) * s * 0.08),
        a + Offset(math.cos(ang) * s * 0.08, math.sin(ang) * s * 0.08),
        _line(t, math.max(0.8, s * 0.018), 0.75),
      );
    }
  },

  /// 田垄
  'furrow': (Canvas c, Offset a, double s, Color t) {
    for (int i = -1; i <= 1; i++) {
      c.drawLine(
        a + Offset(-s * 0.14, i * s * 0.035),
        a + Offset(s * 0.14, i * s * 0.035),
        _line(t, math.max(0.7, s * 0.014), 0.5),
      );
    }
  },

  /// 叶片（涡轮/风机）
  'blade': (Canvas c, Offset a, double s, Color t) {
    for (int i = 0; i < 3; i++) {
      final double ang = i / 3 * math.pi * 2 - math.pi / 2;
      c.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(
            a.dx + math.cos(ang + 0.5) * s * 0.10,
            a.dy + math.sin(ang + 0.5) * s * 0.10,
            a.dx + math.cos(ang) * s * 0.16,
            a.dy + math.sin(ang) * s * 0.16,
          )
          ..quadraticBezierTo(
            a.dx + math.cos(ang - 0.6) * s * 0.08,
            a.dy + math.sin(ang - 0.6) * s * 0.08,
            a.dx,
            a.dy,
          )
          ..close(),
        _fill(t, 0.85),
      );
    }
  },

  /// 纸页
  'page': (Canvas c, Offset a, double s, Color t) {
    c.drawPath(
      Path()
        ..moveTo(a.dx - s * 0.08, a.dy - s * 0.10)
        ..lineTo(a.dx + s * 0.05, a.dy - s * 0.10)
        ..lineTo(a.dx + s * 0.08, a.dy - s * 0.05)
        ..lineTo(a.dx + s * 0.08, a.dy + s * 0.10)
        ..lineTo(a.dx - s * 0.08, a.dy + s * 0.10)
        ..close(),
      _fill(t, 0.35),
    );
  },

  /// 电路走线
  'circuit-trace': (Canvas c, Offset a, double s, Color t) {
    final Paint p = _line(t, math.max(0.8, s * 0.018), 0.9);
    c
      ..drawPath(
        Path()
          ..moveTo(a.dx - s * 0.14, a.dy)
          ..lineTo(a.dx - s * 0.04, a.dy)
          ..lineTo(a.dx - s * 0.04, a.dy + s * 0.08)
          ..lineTo(a.dx + s * 0.14, a.dy + s * 0.08),
        p,
      )
      ..drawCircle(a + Offset(-s * 0.14, 0), s * 0.018, _fill(t, 0.9));
  },

  /// 立柱
  'column': (Canvas c, Offset a, double s, Color t) {
    c
      ..drawRect(
        Rect.fromLTWH(a.dx - s * 0.022, a.dy - s * 0.16, s * 0.044, s * 0.16),
        _fill(t, 0.9),
      )
      ..drawRect(
        Rect.fromLTWH(a.dx - s * 0.04, a.dy - s * 0.18, s * 0.08, s * 0.022),
        _fill(t, 0.9),
      );
  },

  /// 台阶
  'stair': (Canvas c, Offset a, double s, Color t) {
    for (int i = 0; i < 3; i++) {
      c.drawRect(
        Rect.fromLTWH(a.dx - s * 0.12 + i * s * 0.06,
            a.dy - i * s * 0.04, s * 0.08, s * 0.04),
        _fill(t, 0.9),
      );
    }
  },

  /// 渠桥
  'aqueduct': (Canvas c, Offset a, double s, Color t) {
    final Paint p = _line(t, math.max(0.9, s * 0.020), 0.85);
    for (int i = -1; i <= 1; i += 2) {
      c.drawArc(
        Rect.fromCenter(
            center: a + Offset(i * s * 0.07, a.dy * 0), width: s * 0.12, height: s * 0.14),
        math.pi,
        math.pi,
        false,
        p,
      );
    }
  },

  /// 轮缘（八角环）
  'wheel-rim': (Canvas c, Offset a, double s, Color t) {
    final Path p = Path();
    for (int i = 0; i < 8; i++) {
      final double ang = i / 8 * math.pi * 2 + math.pi / 8;
      final Offset pt = a + Offset(math.cos(ang) * s * 0.15, math.sin(ang) * s * 0.15);
      if (i == 0) {
        p.moveTo(pt.dx, pt.dy);
      } else {
        p.lineTo(pt.dx, pt.dy);
      }
    }
    p.close();
    c.drawPath(p, _line(t, math.max(1.0, s * 0.024), 0.9));
  },

  /// 天线阵
  'antenna-array': (Canvas c, Offset a, double s, Color t) {
    for (int i = -1; i <= 1; i++) {
      c.drawLine(
        a + Offset(i * s * 0.05, 0),
        a + Offset(i * s * 0.05, -s * 0.14 - (i == 0 ? s * 0.04 : 0)),
        _line(t, math.max(0.8, s * 0.016), 0.85),
      );
    }
  },

  /// 轨道环
  'ring-orbit': (Canvas c, Offset a, double s, Color t) {
    for (final double r in <double>[0.44, 0.49]) {
      c.drawCircle(a, s * r, _line(t, math.max(0.7, s * 0.012), 0.55));
    }
  },

  /// 吸积流
  'disk-accretion': (Canvas c, Offset a, double s, Color t) {
    for (int i = -1; i <= 1; i += 2) {
      c.drawArc(
        Rect.fromCenter(center: a, width: s * 0.92, height: s * 0.30),
        math.pi * (0.05 + (i > 0 ? 0.5 : 0)),
        math.pi * 0.42,
        false,
        _line(t, math.max(0.8, s * 0.018), 0.7),
      );
    }
  },
};

// ============================================================== 归属与选件

/// 每族的**独占部件**（§4 表最后一列）。同一部件不得出现在两个族里。
const Map<String, String> kExclusivePart = <String, String>{
  'coccus': 'septum',
  'blob': 'bud',
  'bacillus': 'flagellum',
  'spiral': 'pili',
  'cluster': 'spore-cap',
  'fish': 'fin-dorsal',
  'tetrapod': 'leg-pillar',
  'dino': 'frill',
  'mammal': 'ear',
  'primate': 'arm-long',
  'building': 'crenel',
  'singularity': 'ring-orbit',
};

/// 内容表里既有的 7 个 ornament 重新挂到锚点（§3.2 末尾的要求）。
/// `none` 不产生部件。
const Map<String, String> kOrnamentPart = <String, String>{
  'flagella': 'flagellum',
  'cilia': 'cilium',
  'spikes': 'spike',
  'shell': 'shell',
  'antenna': 'antenna',
  'ring': 'ring-orbit',
};

/// ornament -> 部件，**按族覆盖**。
///
/// `antenna` 是唯一必须分族的一个：真正的天线只属于建筑与奇点；
/// 动物挂在 `headTop` 上会变成细长触角带端球，在细头形的子核上像昆虫。
/// 生物学上动物的对应结构是角/冠（`horn` / `skull-crest`），微生物是菌毛（`pili`）。
/// 这样不用改内容行（§6.1 不允许改 assets/），只动表现层的映射。
const Map<String, Map<String, String>> kOrnamentOverride =
    <String, Map<String, String>>{
  // `shell` 在脊椎动物身上没有生物学对应物：龟的背甲已经在子核里，
  // 画成外圈弧只会变成一道划过身体的划痕。空串 = 该族不画。
  'shell': <String, String>{
    'fish': '',
    'tetrapod': '',
    'dino': '',
    'mammal': '',
    'primate': '',
    // 修法 A（2026-12-02）：cluster 同样不画 `shell`。菌落是**离散瓣团**，
    // 外圈双弧在轮廓上读作「轨道环」，直接制造了 cluster↔spiral↔singularity
    // 三方混淆（A3 里 cluster 被答成 spiral）。贝壳/荚壁在菌落上没有对应物。
    'cluster': '',
  },
  // `cilia` 在脊椎动物身上同样没有对应物（纤毛是单细胞结构），
  // 在鱼身上像鳍条、在四足类身上像毛刷，故一并去掉。
  'cilia': <String, String>{
    'fish': '',
    'tetrapod': '',
    'dino': '',
    'mammal': '',
    'primate': '',
  },
  // 修法 A（2026-12-02）：`cilium` 在**原核**生物上也没有对应物 ——
  // 纤毛是真核细胞的膜内褶结构（9+2 微管），球菌/杆菌没有，只作细胞器
  // 名字存在（历史上「纤毛菌」是旧名）。内容行把 coccus 的 ornament 标成
  // cilium，是沿用了旧命名。
  // 生物学后果：coccus 与 blob（真核变形虫，本该有纤毛）画上**同样的毛边**，
  // A3 族间盲测里两族被互相填反。修法：coccus 的 cilium 改画**菌毛**
  // （`pili`，细菌表面短而稀疏的丝），与 blob 的真纤毛在观感上分开。
  'cilium': <String, String>{
    'coccus': 'pili',
    'bacillus': 'pili',
    'spiral': 'pili',
    'cluster': 'pili',
  },
  'antenna': <String, String>{
    'tetrapod': 'horn',
    'dino': 'skull-crest',
    'mammal': 'horn',
    'primate': 'skull-crest',
    'fish': 'fin-dorsal',
    'coccus': 'pili',
    'blob': 'pili',
    'bacillus': 'pili',
    'spiral': 'pili',
    'cluster': 'pili',
  },
};

/// ornament 在该族应画成哪个部件。空串表示该族**不画**这个装饰。
String? ornamentPartFor(String form, String ornament) {
  final Map<String, String>? perForm = kOrnamentOverride[ornament];
  if (perForm != null && perForm.containsKey(form)) {
    final String v = perForm[form]!;
    return v.isEmpty ? null : v;
  }
  return kOrnamentPart[ornament];
}

/// 子核**禁止**挂的部件：子核自带该结构，再挂一次会变成两根竖杆/多余肢体。
///
/// 例：`tetrapod.frog` 的后肢是剪影的一部分（外张蹲姿），再挂 `leg-pillar`
/// 就是在蛙背上插两根柱子；鲸类无腿、蝙蝠与翼龙的肢已并入翼膜，同理。
const Map<String, Set<String>> kKernelBlocks = <String, Set<String>>{
  'tetrapod.frog': <String>{'leg-pillar', 'leg-digitigrade'},
  'mammal.cetacean': <String>{'leg-pillar', 'leg-digitigrade'},
  'mammal.bat': <String>{'leg-pillar', 'leg-digitigrade'},
  'dino.avialan': <String>{'leg-pillar', 'leg-digitigrade'},
  'fish.eel': <String>{'leg-pillar'},
};

/// 子核专属锚点（覆盖族级锚点）。
///
/// 族级锚点是「相对 1×1 框」的比例，按子核包围盒吸附后大多数已贴合；
/// 但**轮廓中空或极端比例的**子核必须单独给：
///   轮子的 `facade` 落在孔里、塔的桅杆顶不在框顶、龟的头在壳前缘而非背部。
const Map<String, Map<String, Offset>> kKernelAnchors =
    <String, Map<String, Offset>>{
  'building.wheel': <String, Offset>{
    'facade': Offset(0.50, 0.16),
    'roof': Offset(0.50, 0.10),
    'ground': Offset(0.50, 0.86),
    'edgeL': Offset(0.20, 0.50),
    'edgeR': Offset(0.80, 0.50),
  },
  'building.mast': <String, Offset>{
    'roof': Offset(0.50, 0.12),
    'facade': Offset(0.50, 0.52),
    'ground': Offset(0.50, 0.86),
  },
  'tetrapod.tortoise': <String, Offset>{
    'head': Offset(0.90, 0.56),
    'backTop': Offset(0.50, 0.30),
  },
  'dino.avialan': <String, Offset>{
    'head': Offset(0.90, 0.34),
    'tail': Offset(0.06, 0.52),
    'backTop': Offset(0.50, 0.30),
  },
  'fish.eel': <String, Offset>{
    'dorsal': Offset(0.52, 0.28),
    'tail': Offset(0.08, 0.44),
  },
};

/// 部件 -> 允许挂的锚点名。`rim` 表示沿轮廓等角取样（极坐标族）。
const Map<String, List<String>> kPartAnchors = <String, List<String>>{
  'flagellum': <String>['poleL', 'tail'],
  'cilium': <String>['rim'],
  'spike': <String>['backTop', 'dorsal'],
  'shell': <String>['center'],
  'antenna': <String>['roof', 'headTop'],
  'ring-orbit': <String>['center'],
  'fin-dorsal': <String>['dorsal'],
  'fin-tail': <String>['tail'],
  'leg-pillar': <String>['legF', 'legH'],
  'leg-digitigrade': <String>['legF', 'legH'],
  'neck': <String>['head'],
  'skull-crest': <String>['headTop', 'head'],
  'frill': <String>['head'],
  'plate': <String>['backTop'],
  'ear': <String>['headTop', 'head'],
  'horn': <String>['head'],
  'tail-club': <String>['tail'],
  'wing-membrane': <String>['backTop'],
  'arm-long': <String>['handL', 'handR'],
  'septum': <String>['center'],
  'bud': <String>['rim'],
  'spore-cap': <String>['rim'],
  'pili': <String>['rim'],
  'crenel': <String>['roof'],
  'gate': <String>['facade'],
  'arch-span': <String>['facade'],
  'dome': <String>['roof'],
  'gable': <String>['roof'],
  'chimney': <String>['roof'],
  'mast': <String>['roof'],
  'spar': <String>['edgeL', 'edgeR'],
  'banner': <String>['roof'],
  'gear': <String>['facade'],
  'spoke': <String>['facade'],
  'furrow': <String>['ground'],
  'blade': <String>['facade'],
  'page': <String>['facade'],
  'circuit-trace': <String>['facade'],
  'column': <String>['baseL', 'baseR'],
  'stair': <String>['ground'],
  'aqueduct': <String>['ground'],
  'wheel-rim': <String>['facade'],
  'antenna-array': <String>['roof'],
  'disk-accretion': <String>['center'],
};

/// 挂 `rim` 的部件画几处：纤毛整周、菌毛半周、出芽/孢子帽只一处。
const Map<String, int> kRimCount = <String, int>{
  'cilium': 12,
  'pili': 8,
  'bud': 1,
  'spore-cap': 1,
};

/// 结构向族可以按 seed 轮换的附加部件池（让 126 个 building 不是同一座塔）。
const Map<String, List<String>> kExtraPartPool = <String, List<String>>{
  'building': <String>[
    'gate',
    'arch-span',
    'dome',
    'gable',
    'chimney',
    'mast',
    'spar',
    'banner',
    'gear',
    'spoke',
    'furrow',
    'blade',
    'page',
    'circuit-trace',
    'column',
    'stair',
    'aqueduct',
    'wheel-rim',
    'antenna-array',
  ],
  'singularity': <String>['disk-accretion', 'antenna-array'],
  'cluster': <String>['bud'],
  'fish': <String>['fin-tail'],
  'dino': <String>['tail-club', 'plate', 'skull-crest'],
  'mammal': <String>['horn', 'leg-pillar'],
  'primate': <String>['skull-crest'],
  'tetrapod': <String>['leg-digitigrade', 'neck'],
  'coccus': <String>['pili'],
  'blob': <String>['furrow'],
  'bacillus': <String>['pili'],
  'spiral': <String>['flagellum'],
};

/// 决定一个实体画哪些部件（≤3，按绘制顺序）。
///
/// 现阶段（§8-3）还没有 `kIdentity[id]`，先用 seed 在「独占部件 + 附加池」里确定性取；
/// §8-4 会把显式绑定放到这个函数之前。
List<String> partsFor(String form, String ornament, int seed) {
  final List<String> out = <String>[];
  final String? o = ornamentPartFor(form, ornament);
  if (o != null && kParts.containsKey(o)) out.add(o);
  final String? ex = kExclusivePart[form];
  if (ex != null && !out.contains(ex)) out.add(ex);
  final List<String> pool = kExtraPartPool[form] ?? const <String>[];
  if (pool.isNotEmpty && out.length < 3) {
    final String pick = pool[seed.abs() % pool.length];
    if (!out.contains(pick)) out.add(pick);
  }
  return out.take(3).toList(growable: false);
}
