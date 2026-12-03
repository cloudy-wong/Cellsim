/// 构成层级的程序化矢量绘制。
///
/// 与 CellPortrait 的分工：CellPortrait 画「一个物种的整体肖像」；
/// 本文件画它展开后的**构成子节点** —— 系统、组织、细胞、细胞器。
/// 每个 shape 有独立的几何构造，不用同一个细胞轮廓套所有层级：
///   - 细胞膜：磷脂双分子层（两排圆头 + 尾）
///   - 线粒体：胶囊外膜 + 内嵴褶皱
///   - 细胞核：双层核膜 + 核仁 + 核孔
///   - 核糖体：大小两个亚基
///   - 上皮组织：一列带核的扁平细胞 + 基底膜
///   - 肌肉组织：梭形纤维 + 横纹
///   - 神经组织：胞体 + 树突 + 轴突
///   - 循环系统：主干血管 + 分支
///   - 消化系统：盘曲管道
///   - 骨骼系统：骨干 + 两端骨骺
/// 全部由 Canvas 路径生成，不引入贴图；颜色由调用方从内容 palette 传入。
library;

import 'dart:math' as math;
import 'dart:ui';

import '../data/composition.dart';

class CompositionPainter {
  const CompositionPainter._();

  /// 在 [box] 内画一个构成节点。[color] 取父物种的调色板主色。
  static void paint(
    Canvas canvas,
    Rect box,
    CompositionPart part, {
    required Color color,
    required Color dark,
    double time = 0,
    bool animate = true,
  }) {
    if (box.isEmpty) return;
    final double s = math.min(box.width, box.height);
    if (s < 6) return;
    final Offset c = box.center;
    final Paint stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, s * 0.018)
      ..color = color;
    final Paint fill = Paint()..color = color.withValues(alpha: 0.16);

    switch (part.shape) {
      case 'membrane':
        _membrane(canvas, c, s, color, dark);
      case 'nucleus':
        _nucleus(canvas, c, s, color, dark);
      case 'mitochondrion':
        _mitochondrion(canvas, c, s, color, dark);
      case 'ribosome':
        _ribosome(canvas, c, s, color, dark);
      case 'vacuole':
        _vacuole(canvas, c, s, color, dark);
      case 'cell':
        _cell(canvas, box, color, dark, time, animate);
      case 'epithelium':
        _epithelium(canvas, box, color, dark);
      case 'muscle':
        _muscle(canvas, box, color, dark);
      case 'nerve':
        _nerve(canvas, box, color, dark);
      case 'connective':
        _connective(canvas, box, color, dark);
      case 'vessel':
        _vessel(canvas, box, color, dark);
      case 'tube':
        _tube(canvas, box, color, dark);
      case 'bone':
        _bone(canvas, box, color, dark);
      case 'neuron':
        _neuron(canvas, box, color, dark);
      case 'organism':
      case 'colony':
        // 个体/群体本体由 CellPortrait 在父节点画；这里只补一层定位环。
        canvas.drawCircle(
          c,
          s * 0.44,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2
            ..color = color.withValues(alpha: 0.6),
        );
      default:
        canvas.drawCircle(c, s * 0.34, fill..style = PaintingStyle.fill);
        canvas.drawCircle(c, s * 0.34, stroke);
    }
  }

  // ---------------------------------------------------------------- 细胞器

  static void _membrane(
    Canvas canvas,
    Offset c,
    double s,
    Color color,
    Color dark,
  ) {
    // 磷脂双分子层：内外两圈亲水头，中间一圈疏水尾短线。
    final double ro = s * 0.40;
    final double ri = s * 0.30;
    const int n = 22;
    for (int i = 0; i < n; i++) {
      final double a = i * math.pi * 2 / n;
      final Offset ho = c + Offset(math.cos(a), math.sin(a)) * ro;
      final Offset hi = c + Offset(math.cos(a), math.sin(a)) * ri;
      canvas.drawLine(
        ho,
        hi,
        Paint()
          ..strokeWidth = math.max(0.6, s * 0.012)
          ..color = color.withValues(alpha: 0.45),
      );
      canvas.drawCircle(ho, s * 0.024, Paint()..color = color);
      canvas.drawCircle(hi, s * 0.024, Paint()..color = color.withValues(alpha: 0.7));
    }
  }

  static void _nucleus(
    Canvas canvas,
    Offset c,
    double s,
    Color color,
    Color dark,
  ) {
    canvas.drawCircle(
      c,
      s * 0.40,
      Paint()..color = color.withValues(alpha: 0.13),
    );
    // 双层核膜
    for (final double r in <double>[s * 0.40, s * 0.35]) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.8, s * 0.016)
          ..color = color,
      );
    }
    // 核孔
    const int pores = 10;
    for (int i = 0; i < pores; i++) {
      final double a = i * math.pi * 2 / pores;
      canvas.drawCircle(
        c + Offset(math.cos(a), math.sin(a)) * s * 0.375,
        s * 0.018,
        Paint()..color = dark,
      );
    }
    // 核仁
    canvas.drawCircle(
      c + Offset(s * 0.06, -s * 0.04),
      s * 0.11,
      Paint()..color = color.withValues(alpha: 0.75),
    );
  }

  static void _mitochondrion(
    Canvas canvas,
    Offset c,
    double s,
    Color color,
    Color dark,
  ) {
    final Rect outer = Rect.fromCenter(
      center: c,
      width: s * 0.74,
      height: s * 0.42,
    );
    final RRect rr = RRect.fromRectAndRadius(outer, Radius.circular(s * 0.21));
    canvas.drawRRect(rr, Paint()..color = color.withValues(alpha: 0.16));
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, s * 0.018)
        ..color = color,
    );
    // 内嵴：交替向上下伸出的褶皱，不闭合。
    final Paint crista = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.7, s * 0.014)
      ..color = color.withValues(alpha: 0.85);
    for (int i = -2; i <= 2; i++) {
      final double x = c.dx + i * s * 0.12;
      final bool up = i.isEven;
      final Path p = Path()
        ..moveTo(x, c.dy + (up ? s * 0.14 : -s * 0.14))
        ..lineTo(x + s * 0.03, c.dy + (up ? -s * 0.10 : s * 0.10));
      canvas.drawPath(p, crista);
    }
  }

  static void _ribosome(
    Canvas canvas,
    Offset c,
    double s,
    Color color,
    Color dark,
  ) {
    // 真核核糖体 = 大亚基 + 小亚基，两圆相切而非同心。
    canvas.drawCircle(
      c + Offset(0, s * 0.08),
      s * 0.22,
      Paint()..color = color.withValues(alpha: 0.80),
    );
    canvas.drawCircle(
      c + Offset(0, -s * 0.16),
      s * 0.15,
      Paint()..color = color.withValues(alpha: 0.55),
    );
    canvas.drawCircle(
      c + Offset(0, s * 0.08),
      s * 0.07,
      Paint()..color = dark,
    );
  }

  static void _vacuole(
    Canvas canvas,
    Offset c,
    double s,
    Color color,
    Color dark,
  ) {
    canvas.drawCircle(
      c,
      s * 0.36,
      Paint()..color = color.withValues(alpha: 0.10),
    );
    canvas.drawCircle(
      c,
      s * 0.36,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, s * 0.016)
        ..color = color.withValues(alpha: 0.9),
    );
    // 液泡内的储存颗粒
    for (int i = 0; i < 3; i++) {
      final double a = i * 2.1;
      canvas.drawCircle(
        c + Offset(math.cos(a), math.sin(a)) * s * 0.14,
        s * 0.026,
        Paint()..color = color.withValues(alpha: 0.5),
      );
    }
  }

  // ---------------------------------------------------------------- 细胞

  static void _cell(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
    double time,
    bool animate,
  ) {
    final Offset c = box.center;
    final double s = math.min(box.width, box.height);
    // 细胞膜双圈
    canvas.drawCircle(
      c,
      s * 0.42,
      Paint()..color = color.withValues(alpha: 0.10),
    );
    for (final double r in <double>[s * 0.42, s * 0.38]) {
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.7, s * 0.012)
          ..color = color.withValues(alpha: 0.9),
      );
    }
    // 核
    canvas.drawCircle(
      c + Offset(s * 0.06, -s * 0.03),
      s * 0.15,
      Paint()..color = color.withValues(alpha: 0.55),
    );
    canvas.drawCircle(
      c + Offset(s * 0.09, -s * 0.05),
      s * 0.05,
      Paint()..color = dark,
    );
    // 线粒体（两个，错开相位漂移）
    for (int i = 0; i < 2; i++) {
      final double drift = animate ? math.sin(time * 0.8 + i * 2.0) * s * 0.02 : 0;
      _mitochondrion(
        canvas,
        c + Offset(-s * 0.15 + drift, s * 0.16 + i * s * 0.06),
        s * 0.42,
        color,
        dark,
      );
    }
  }

  // ---------------------------------------------------------------- 组织

  static void _epithelium(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 基底膜
    canvas.drawLine(
      Offset(box.left + 2, box.bottom - box.height * 0.14),
      Offset(box.right - 2, box.bottom - box.height * 0.14),
      Paint()
        ..strokeWidth = math.max(0.8, box.height * 0.02)
        ..color = color.withValues(alpha: 0.5),
    );
    // 一列扁平细胞，顶端圆、底端贴基底膜
    const int count = 5;
    final double w = box.width / count;
    final double top = box.top + box.height * 0.12;
    final double bottom = box.bottom - box.height * 0.15;
    for (int i = 0; i < count; i++) {
      final Rect cell = Rect.fromLTWH(
        box.left + i * w + 1,
        top,
        w - 2,
        bottom - top,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(cell, Radius.circular(w * 0.28)),
        Paint()..color = color.withValues(alpha: 0.13),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(cell, Radius.circular(w * 0.28)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.6, w * 0.035)
          ..color = color,
      );
      canvas.drawCircle(
        cell.center,
        w * 0.11,
        Paint()..color = color.withValues(alpha: 0.85),
      );
    }
  }

  static void _muscle(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 梭形肌纤维 + 横纹
    const int fibers = 3;
    final double h = box.height / fibers;
    for (int i = 0; i < fibers; i++) {
      final double cy = box.top + (i + 0.5) * h;
      final Rect f = Rect.fromLTWH(
        box.left + box.width * 0.08,
        cy - h * 0.34,
        box.width * 0.84,
        h * 0.68,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(f, Radius.circular(h * 0.34)),
        Paint()..color = color.withValues(alpha: 0.14),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(f, Radius.circular(h * 0.34)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.6, h * 0.05)
          ..color = color,
      );
      for (int k = 1; k < 6; k++) {
        final double x = f.left + k * f.width / 6;
        canvas.drawLine(
          Offset(x, f.top + h * 0.10),
          Offset(x, f.bottom - h * 0.10),
          Paint()
            ..strokeWidth = math.max(0.5, h * 0.03)
            ..color = color.withValues(alpha: 0.55),
        );
      }
      canvas.drawCircle(
        f.center,
        h * 0.10,
        Paint()..color = color.withValues(alpha: 0.75),
      );
    }
  }

  static void _nerve(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 三个神经元，胞体 + 树突 + 轴突，彼此有突触间隙。
    final List<Offset> somas = <Offset>[
      Offset(box.left + box.width * 0.26, box.top + box.height * 0.36),
      Offset(box.left + box.width * 0.70, box.top + box.height * 0.30),
      Offset(box.left + box.width * 0.48, box.top + box.height * 0.76),
    ];
    final double r = math.min(box.width, box.height) * 0.085;
    for (int i = 0; i < somas.length; i++) {
      final Offset s = somas[i];
      for (int d = 0; d < 4; d++) {
        final double a = d * math.pi / 2 + i * 0.4;
        canvas.drawLine(
          s,
          s + Offset(math.cos(a), math.sin(a)) * r * 2.6,
          Paint()
            ..strokeWidth = math.max(0.6, r * 0.18)
            ..color = color.withValues(alpha: 0.6),
        );
      }
      canvas.drawCircle(s, r, Paint()..color = color.withValues(alpha: 0.85));
      canvas.drawCircle(s, r * 0.35, Paint()..color = dark);
    }
  }

  static void _connective(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 胶原纤维交错成网 + 散在细胞
    for (int i = 0; i < 5; i++) {
      final double y = box.top + (i + 0.5) * box.height / 5;
      final Path p = Path()
        ..moveTo(box.left + 2, y)
        ..quadraticBezierTo(
          box.left + box.width * 0.5,
          y + (i.isEven ? 1 : -1) * box.height * 0.10,
          box.right - 2,
          y,
        );
      canvas.drawPath(
        p,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.6, box.height * 0.014)
          ..color = color.withValues(alpha: 0.55),
      );
    }
    for (int i = 0; i < 3; i++) {
      final Offset at = Offset(
        box.left + box.width * (0.24 + i * 0.26),
        box.top + box.height * (0.34 + (i % 2) * 0.30),
      );
      canvas.drawCircle(
        at,
        math.min(box.width, box.height) * 0.07,
        Paint()..color = color.withValues(alpha: 0.8),
      );
    }
  }

  // ---------------------------------------------------------------- 系统

  static void _vessel(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 主干 + 分叉：从左上流向右下，模拟动脉树。
    final Offset root = Offset(box.left + box.width * 0.12, box.top + box.height * 0.52);
    final Path trunk = Path()
      ..moveTo(root.dx, root.dy)
      ..cubicTo(
        box.left + box.width * 0.42,
        box.top + box.height * 0.52,
        box.left + box.width * 0.60,
        box.top + box.height * 0.30,
        box.right - box.width * 0.10,
        box.top + box.height * 0.26,
      );
    canvas.drawPath(
      trunk,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, box.height * 0.09)
        ..color = color.withValues(alpha: 0.75),
    );
    for (int i = 0; i < 3; i++) {
      final double x = box.left + box.width * (0.30 + i * 0.20);
      final double y = box.top + box.height * (0.48 - i * 0.07);
      canvas.drawLine(
        Offset(x, y),
        Offset(x + box.width * 0.07, y + box.height * 0.22),
        Paint()
          ..strokeWidth = math.max(0.7, box.height * 0.035)
          ..color = color.withValues(alpha: 0.6),
      );
    }
    canvas.drawCircle(
      root,
      math.min(box.width, box.height) * 0.09,
      Paint()..color = color.withValues(alpha: 0.9),
    );
  }

  static void _tube(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 盘曲的消化道：一条蛇形路径 + 两端开口。
    final Path p = Path();
    const int seg = 6;
    for (int i = 0; i <= seg; i++) {
      final double t = i / seg;
      final double x = box.left + box.width * (0.10 + t * 0.80);
      final double y = box.top + box.height * (0.5 + math.sin(t * math.pi * 3) * 0.30);
      if (i == 0) {
        p.moveTo(x, y);
      } else {
        p.lineTo(x, y);
      }
    }
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.2, box.height * 0.13)
        ..color = color.withValues(alpha: 0.22),
    );
    canvas.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, box.height * 0.035)
        ..color = color.withValues(alpha: 0.9),
    );
  }

  static void _bone(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 长骨：中段骨干 + 两端骨骺（各两个圆）。
    final Offset c = box.center;
    final double len = box.width * 0.62;
    final double thick = math.max(2.0, box.height * 0.16);
    canvas.drawLine(
      c + Offset(-len / 2, 0),
      c + Offset(len / 2, 0),
      Paint()
        ..strokeWidth = thick
        ..color = color.withValues(alpha: 0.24),
    );
    canvas.drawLine(
      c + Offset(-len / 2, 0),
      c + Offset(len / 2, 0),
      Paint()
        ..strokeWidth = math.max(0.8, thick * 0.16)
        ..color = color.withValues(alpha: 0.9),
    );
    for (final double sign in <double>[-1, 1]) {
      final Offset end = c + Offset(sign * len / 2, 0);
      for (final double dy in <double>[-1, 1]) {
        canvas.drawCircle(
          end + Offset(0, dy * thick * 0.55),
          thick * 0.48,
          Paint()..color = color.withValues(alpha: 0.72),
        );
      }
    }
  }

  static void _neuron(
    Canvas canvas,
    Rect box,
    Color color,
    Color dark,
  ) {
    // 单个神经元放大：胞体 + 多树突 + 长轴突 + 末梢。
    final Offset soma = Offset(
      box.left + box.width * 0.34,
      box.top + box.height * 0.52,
    );
    final double r = math.min(box.width, box.height) * 0.12;
    for (int i = 0; i < 6; i++) {
      final double a = math.pi * 0.5 + i * math.pi / 6;
      canvas.drawLine(
        soma,
        soma + Offset(math.cos(a), math.sin(a)) * r * 2.8,
        Paint()
          ..strokeWidth = math.max(0.6, r * 0.18)
          ..color = color.withValues(alpha: 0.6),
      );
    }
    final Offset axonEnd = Offset(box.right - box.width * 0.08, box.top + box.height * 0.28);
    canvas.drawLine(
      soma,
      axonEnd,
      Paint()
        ..strokeWidth = math.max(0.8, r * 0.22)
        ..color = color.withValues(alpha: 0.9),
    );
    for (int i = 0; i < 3; i++) {
      canvas.drawCircle(
        axonEnd + Offset(0, (i - 1) * r * 0.7),
        r * 0.22,
        Paint()..color = color.withValues(alpha: 0.8),
      );
    }
    canvas.drawCircle(soma, r, Paint()..color = color.withValues(alpha: 0.85));
    canvas.drawCircle(soma, r * 0.38, Paint()..color = dark);
  }
}
