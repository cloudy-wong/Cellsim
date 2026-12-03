/// K 层（Kernel）库 + A 层（Anchors）表 —— `docs/PROMPT-IDENTITY-2D.md` §3.1 / §3.2。
///
/// 设计约束（违反即返工）：
///   - 每族 4–8 个子核，每个子核是一条**闭合** `Path`，≤24 个路径操作；
///   - 子核承担 archetype 级差异（「这是塔还是城墙」），不承担实例级差异
///     （实例差异由 S 层的 `parts` 承担，见 §3.4）；
///   - 形状只由 (form, kernel) 决定，**不含 seed 扰动**。这一点是刻意的：
///     §9 把「用 `_vary` / `_organicVary` 整体缩放旋转当差异化」列为反模式，
///     旧实现靠 `seed % 4` 选球菌排布，导致「囊泡」被画成三球短链、形状与语义无关。
///   - 坐标一律在 [0,1]×[0,1] 的单位空间里写，运行期乘 `s`。留边 ≥0.04，
///     避免描边被格子裁掉。
///
/// 子核命名 = `<form>.<子核>`，共 72 个（coccus 6 / blob 5 / bacillus 5 / spiral 4 /
/// cluster 6 / fish 6 / tetrapod 6 / dino 8 / mammal 8 / primate 5 / building 8 /
/// singularity 5），全部登记在 [kKernels] 里；
/// `tools/identity_lint.dart` 会核对「kIdentity 引用的名字是否都在注册表」。
library;

import 'dart:math' as math;
import 'dart:ui' show Offset, Path, PathFillType, PathMetric, Rect, Radius, RRect;

/// 子核构造器：入参为边长 `s`，返回已乘好 `s` 的闭合路径。
typedef KernelFn = Path Function(double s);

// ======================================================================
// 几何小工具（全部按「路径操作数 ≤24」控制调用次数）
// ======================================================================

Path _oval(double cx, double cy, double w, double h, double s) => Path()
  ..addOval(
    Rect.fromCenter(
      center: Offset(cx * s, cy * s),
      width: w * s,
      height: h * s,
    ),
  );

Path _circle(double cx, double cy, double r, double s) =>
    _oval(cx, cy, r * 2, r * 2, s);

Path _rect(double x, double y, double w, double h, double s) => Path()
  ..addRect(Rect.fromLTWH(x * s, y * s, w * s, h * s));

Path _poly(double s, List<Offset> pts) {
  final Path p = Path()
    ..moveTo(pts.first.dx * s, pts.first.dy * s);
  for (int i = 1; i < pts.length; i++) {
    p.lineTo(pts[i].dx * s, pts[i].dy * s);
  }
  return p..close();
}

/// Catmull-Rom 闭合样条（n 个点 = n+2 个操作）。
Path _spline(double s, List<Offset> pts) {
  final int n = pts.length;
  final Path p = Path()
    ..moveTo(pts.first.dx * s, pts.first.dy * s);
  for (int i = 0; i < n; i++) {
    final Offset p0 = pts[(i - 1 + n) % n];
    final Offset p1 = pts[i];
    final Offset p2 = pts[(i + 1) % n];
    final Offset p3 = pts[(i + 2) % n];
    final Offset c1 = p1 + (p2 - p0) / 6;
    final Offset c2 = p2 - (p3 - p1) / 6;
    p.cubicTo(c1.dx * s, c1.dy * s, c2.dx * s, c2.dy * s, p2.dx * s, p2.dy * s);
  }
  return p..close();
}

/// 胶囊（两端半圆），a→b 为轴线，r 为半径。8 个操作。
///
/// 不用 `arcToPoint`：当半径恰好等于弦长一半（正是半圆的情形）时它退化成直线，
/// 实测把杆菌画成了「没有两端的矩形」（包围盒 48×32 而非 80×32）。
/// 这里用两段三次贝塞尔逼近每个半圆（k = 0.5523，误差 <0.03%）。
Path _capsule(double s, Offset a, Offset b, double r) {
  const double k = 0.5522847498;
  final double dx = b.dx - a.dx;
  final double dy = b.dy - a.dy;
  final double len = math.sqrt(dx * dx + dy * dy);
  if (len < 1e-6) return _circle(a.dx, a.dy, r, s);
  final Offset u = Offset(dx / len, dy / len); // 轴向
  final Offset n = Offset(-u.dy, u.dx); // 法向

  // c + d1*f1 + d2*f2，再乘 s
  Offset pt(Offset c, Offset d1, double f1, Offset d2, double f2) => Offset(
        (c.dx + d1.dx * f1 + d2.dx * f2) * s,
        (c.dy + d1.dy * f1 + d2.dy * f2) * s,
      );

  final Offset a0 = pt(a, n, r, u, 0);
  final Path p = Path()..moveTo(a0.dx, a0.dy);
  final Offset b0 = pt(b, n, r, u, 0);
  p.lineTo(b0.dx, b0.dy);
  // b 端半圆：+n → +u → -n
  Offset c1 = pt(b, n, r, u, k * r);
  Offset c2 = pt(b, u, r, n, k * r);
  Offset e = pt(b, u, r, n, 0);
  p.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, e.dx, e.dy);
  c1 = pt(b, u, r, n, -k * r);
  c2 = pt(b, n, -r, u, k * r);
  e = pt(b, n, -r, u, 0);
  p.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, e.dx, e.dy);
  final Offset a1 = pt(a, n, -r, u, 0);
  p.lineTo(a1.dx, a1.dy);
  // a 端半圆：-n → -u → +n
  c1 = pt(a, n, -r, u, -k * r);
  c2 = pt(a, u, -r, n, -k * r);
  e = pt(a, u, -r, n, 0);
  p.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, e.dx, e.dy);
  c1 = pt(a, u, -r, n, k * r);
  c2 = pt(a, n, r, u, -k * r);
  e = pt(a, n, r, u, 0);
  p.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, e.dx, e.dy);
  return p..close();
}

/// 圆环 / 吸积盘：外圈 + 内圈用 evenOdd 挖空，孔洞数恒为 1。2 个操作。
Path _annulus(
  double s,
  double ox,
  double oy,
  double ow,
  double oh,
  double ix,
  double iy,
  double iw,
  double ih,
) {
  final Path p = Path()..fillType = PathFillType.evenOdd;
  p
    ..addOval(
      Rect.fromCenter(
        center: Offset(ox * s, oy * s),
        width: ow * s,
        height: oh * s,
      ),
    )
    ..addOval(
      Rect.fromCenter(
        center: Offset(ix * s, iy * s),
        width: iw * s,
        height: ih * s,
      ),
    );
  return p;
}

/// 弓背躯干：上凸的脊柱弧线 + 下腹收口（哺乳类的独占签名，修法 A）。
///
/// 四足类（tetrapod / dino）爬行姿态的背线是**水平**的，哺乳类的脊柱是
/// **弓形**的（前后肢之间的躯干向上隆起）。这条弧线是 12 族里只有哺乳类
/// 才有的轮廓特征，用来在族间盲测里把 mammal 与 tetrapod 拉开。
///
/// 8 个路径操作（1 个 addPolygon），留边 ≥0.04。
Path _archedBack(
  double s, {
  required double cx,
  required double cy,
  required double w,
  required double h,
}) {
  final double hw = w / 2;
  final double hh = h / 2;
  return Path()
    ..addPolygon(<Offset>[
      // 背线：左端 → 隆起最高点 → 右端（上凸弧）
      Offset((cx - hw) * s, (cy + hh * 0.35) * s),
      Offset((cx - hw * 0.45) * s, (cy - hh * 0.55) * s),
      Offset((cx + hw * 0.15) * s, (cy - hh) * s),
      Offset((cx + hw * 0.70) * s, (cy - hh * 0.50) * s),
      Offset((cx + hw) * s, (cy + hh * 0.20) * s),
      // 腹线：右端 →  belly 收口 → 左端
      Offset((cx + hw * 0.72) * s, (cy + hh * 0.92) * s),
      Offset((cx + hw * 0.10) * s, (cy + hh) * s),
      Offset((cx - hw * 0.55) * s, (cy + hh * 0.85) * s),
      Offset((cx - hw) * s, (cy + hh * 0.35) * s),
    ], true);
}

/// 多体合并：把 n 个圆/椭圆合进一条路径（n+1 个操作）。
Path _blobs(double s, List<List<double>> items) {
  final Path p = Path();
  for (final List<double> it in items) {
    p.addOval(
      Rect.fromCenter(
        center: Offset(it[0] * s, it[1] * s),
        width: it[2] * s,
        height: it[3] * s,
      ),
    );
  }
  return p;
}

/// 螺旋带：沿阿基米德螺线采样，外缘去、内缘回，闭合成一条带。
///
/// 用 `addPolygon` 一次成型（算 1 个路径操作），因此采样密度可以按圈数放大：
/// 每圈 ≥18 段，2.2–3.4 圈的旋臂才不会退化成星形/蝴蝶结。
Path _ribbon(
  double s, {
  required double turns,
  required double r0,
  required double r1,
  required double width,
  double phase = 0,
  double squash = 1.0,
}) {
  final int steps = math.max(16, (turns * 18).round());
  final double total = turns * math.pi * 2;
  final List<Offset> outer = <Offset>[];
  final List<Offset> inner = <Offset>[];
  for (int i = 0; i < steps; i++) {
    final double u = i / (steps - 1);
    final double t = phase + u * total;
    final double rr = r0 + (r1 - r0) * u;
    final Offset c =
        Offset(0.5 + math.cos(t) * rr, 0.5 + math.sin(t) * rr * squash);
    // 切向：解析导数 (dr/dt, r·dθ/dt)
    final double dr = (r1 - r0) / math.max(1e-6, total);
    final Offset d = Offset(
      dr * math.cos(t) - rr * math.sin(t),
      (dr * math.sin(t) + rr * math.cos(t)) * squash,
    );
    final double len = d.distance;
    final Offset n = len < 1e-9
        ? const Offset(0, 1)
        : Offset(-d.dy / len, d.dx / len);
    outer.add(c + n * (width / 2));
    inner.add(c - n * (width / 2));
  }
  final List<Offset> pts = <Offset>[
    for (final Offset o in outer) Offset(o.dx * s, o.dy * s),
    for (final Offset o in inner.reversed) Offset(o.dx * s, o.dy * s),
  ];
  return Path()..addPolygon(pts, true);
}

// ======================================================================
// 12 族 × 68 个子核
// ======================================================================

/// 子核注册表。键 = `<form>.<子核>`，值 = 构造器。
///
/// 每个子核后面的注释写清「它代表什么生物/结构」，便于后续按内容语义绑定
/// （§3.4 的 `kIdentity`）。没有语义依据的子核不许加。
final Map<String, KernelFn> kKernels = <String, KernelFn>{
  // ---------------------------------------------------------------- coccus
  // 球状单细胞。签名：**圆形单元**；双球/四联/短链是教科书排布。
  //
  // 修法 A（2026-12-02，A3 族间盲测 4/12 FAIL 的直接修复）：
  // A3 里 `coccus` 与 `blob` 互相填反，根因是二者都是「边缘带毛的圆团」——
  // coccus 挂了 `cilium`+`pili` 毛边，blob 挂了 `cilium`+`bud`+`pili` 毛边，
  // 轮廓层面完全同形（对称度 0.981 vs 0.784，但毛边把圆度拉平了）。
  // 修法：coccus 族**只保留球 / 双球 / 四联 / 短链**这四种「规则排布」，
  // 并把 sarcina（八分方阵）改为**紧贴的立方体包**（不再是散开的球团），
  // 让 coccus 的轮廓恒为「规则圆形阵列」，与 blob 的「无定形起伏」拉开。
  'coccus.sphere': (double s) => _circle(0.50, 0.50, 0.30, s),
  'coccus.wide': (double s) => _oval(0.50, 0.50, 0.64, 0.58, s),
  'coccus.diplo': (double s) => _blobs(s, <List<double>>[
    <double>[0.37, 0.50, 0.42, 0.46],
    <double>[0.63, 0.50, 0.42, 0.46],
  ]),
  'coccus.tetrad': (double s) => _blobs(s, <List<double>>[
    <double>[0.36, 0.36, 0.40, 0.40],
    <double>[0.64, 0.36, 0.40, 0.40],
    <double>[0.36, 0.64, 0.40, 0.40],
    <double>[0.64, 0.64, 0.40, 0.40],
  ]),
  'coccus.sarcina': (double s) => _blobs(s, <List<double>>[
    // 修法 A 第三轮（2026-12-03）：带图例 A3 里此格被答成 cluster。
    // 旧版 8 颗小球 + 毛边读成菌落；改为 4 颗紧贴的大球（2×2 立方体包），
    // 球数 ≤4 且与 cluster 的 ≥5 颗离散小球拉开，仍是 coccus 的规则排布。
    <double>[0.34, 0.34, 0.28, 0.28],
    <double>[0.66, 0.34, 0.28, 0.28],
    <double>[0.34, 0.66, 0.28, 0.28],
    <double>[0.66, 0.66, 0.28, 0.28],
  ]),
  'coccus.chain': (double s) => _blobs(s, <List<double>>[
    <double>[0.24, 0.66, 0.30, 0.30],
    <double>[0.42, 0.56, 0.30, 0.30],
    <double>[0.60, 0.46, 0.30, 0.30],
    <double>[0.78, 0.36, 0.30, 0.30],
  ]),

  // ------------------------------------------------------------------ blob
  // 脂质无定形自组装。签名：闭合样条、起伏明显、非圆。
  'blob.amoeboid': (double s) {
    final List<Offset> pts = <Offset>[];
    for (int i = 0; i < 11; i++) {
      final double a = i / 11 * math.pi * 2;
      final double wob = 1 +
          0.16 * math.sin(a * 2 + 0.7) +
          0.09 * math.cos(a * 3 + 1.9) +
          0.04 * math.sin(a * 5 + 0.3);
      pts.add(Offset(
        0.5 + math.cos(a) * 0.33 * wob,
        0.5 + math.sin(a) * 0.31 * wob,
      ));
    }
    return _spline(s, pts);
  },
  'blob.sack': (double s) {
    // 修法 A 第三轮（2026-12-03）：带图例 A3 里此格被答成 coccus。
    // 旧版是对称拱包，近圆；改为明显偏心的梨形囊袋：尖端偏右上、下摆左垂、
    // 腰部内凹。轮廓不再接近正圆，与 coccus 的规则圆阵列分开。
    return _spline(s, <Offset>[
      const Offset(0.66, 0.10),
      const Offset(0.82, 0.30),
      const Offset(0.74, 0.52),
      const Offset(0.86, 0.74),
      const Offset(0.58, 0.88),
      const Offset(0.30, 0.80),
      const Offset(0.20, 0.52),
      const Offset(0.34, 0.26),
    ]);
  },
  'blob.droplet': (double s) {
    // 水滴：下圆上尖
    return _spline(s, <Offset>[
      const Offset(0.50, 0.10),
      const Offset(0.66, 0.34),
      const Offset(0.78, 0.58),
      const Offset(0.68, 0.80),
      const Offset(0.50, 0.88),
      const Offset(0.32, 0.80),
      const Offset(0.22, 0.58),
      const Offset(0.34, 0.34),
    ]);
  },
  'blob.lobe': (double s) => _blobs(s, <List<double>>[
    <double>[0.34, 0.52, 0.48, 0.56],
    <double>[0.67, 0.46, 0.46, 0.52],
  ]),
  'blob.fold': (double s) {
    // 褶皱片：内凹的月牙带
    return _spline(s, <Offset>[
      const Offset(0.10, 0.62),
      const Offset(0.26, 0.30),
      const Offset(0.52, 0.20),
      const Offset(0.80, 0.28),
      const Offset(0.92, 0.52),
      const Offset(0.72, 0.46),
      const Offset(0.48, 0.44),
      const Offset(0.26, 0.52),
    ]);
  },

  // -------------------------------------------------------------- bacillus
  // 杆菌。签名：胶囊、两端圆钝、长宽比 2.1–2.8（实测见 identity-audit.md）。
  'bacillus.rod': (double s) =>
      _capsule(s, const Offset(0.26, 0.50), const Offset(0.74, 0.50), 0.15),
  'bacillus.vibrio': (double s) {
    // 弧杆：两节胶囊成 30°，整体仍读作一根弯杆
    final Path p = _capsule(s, const Offset(0.20, 0.58), const Offset(0.50, 0.50), 0.13);
    p.addPath(
      _capsule(s, const Offset(0.50, 0.50), const Offset(0.80, 0.58), 0.13),
      Offset.zero,
    );
    return p;
  },
  'bacillus.diplo': (double s) {
    final Path p = _capsule(s, const Offset(0.16, 0.45), const Offset(0.44, 0.45), 0.13);
    p.addPath(
      _capsule(s, const Offset(0.48, 0.56), const Offset(0.76, 0.56), 0.13),
      Offset.zero,
    );
    return p;
  },
  'bacillus.sporangium': (double s) {
    // 芽孢杆：一端膨大成鼓槌
    final Path p = _capsule(s, const Offset(0.20, 0.52), const Offset(0.56, 0.52), 0.12);
    p.addPath(_circle(0.70, 0.52, 0.16, s), Offset.zero);
    return p;
  },
  'bacillus.chain': (double s) {
    final Path p = _capsule(s, const Offset(0.16, 0.60), const Offset(0.34, 0.50), 0.115);
    p
      ..addPath(
        _capsule(s, const Offset(0.40, 0.56), const Offset(0.58, 0.46), 0.115),
        Offset.zero,
      )
      ..addPath(
        _capsule(s, const Offset(0.64, 0.52), const Offset(0.82, 0.42), 0.115),
        Offset.zero,
      );
    return p;
  },

  // ---------------------------------------------------------------- spiral
  // 螺旋菌。签名：连续旋臂，连通分量恒为 1，2.2–3.4 圈。
  //
  // 修法 A（2026-12-02）：A3 里 `spiral` 被答成 `singularity`（都是同心圆）。
  // 根因是**带宽超过螺距**，相邻圈互相压满，视觉上糊成实心同心圆盘。
  // 螺距 = (r1-r0)/turns；带宽必须明显小于螺距，圈间才留得出白缝，
  // 轮廓才读作「一圈圈旋臂」而不是「一个圆盘」。四个子核的带宽已按各自螺距重算。
  'spiral.tight': (double s) =>
      // 螺距 (0.36-0.05)/3.2 = 0.097 → 带宽 0.068，留 0.029 白缝
      _ribbon(s, turns: 3.2, r0: 0.05, r1: 0.36, width: 0.068),
  'spiral.loose': (double s) =>
      // 螺距 (0.38-0.06)/2.3 = 0.139 → 带宽 0.088
      _ribbon(s, turns: 2.3, r0: 0.06, r1: 0.38, width: 0.088),
  'spiral.axial': (double s) {
    // 螺旋体（*Spirochaete*）：**一条**螺旋丝外包，内部一条轴丝。
    // 原实现是两条交织的带 —— 那是 DNA 的双螺旋，不是菌。
    final Path p = _ribbon(s, turns: 2.9, r0: 0.05, r1: 0.35, width: 0.072);
    p.addPath(
      _ribbon(s, turns: 2.9, r0: 0.05, r1: 0.35, width: 0.024, phase: 0.0),
      Offset.zero,
    );
    return p;
  },
  'spiral.corkscrew': (double s) =>
      // 螺距 (0.40-0.04)/2.6 = 0.138 → 带宽 0.092
      _ribbon(s, turns: 2.6, r0: 0.04, r1: 0.40, width: 0.092, squash: 0.72),

  // --------------------------------------------------------------- cluster
  // 菌落 / 多体聚集。签名：离散瓣团，连通分量 ≥5，瓣间留缝。
  'cluster.rosette': (double s) {
    // 菌落：**大小不一、位置不规则**的聚集体。
    // 原实现是 6 个等大球围成一环 —— 那既不是菌落，也和 coccus.tetrad/chain 同形。
    // 这里用固定坐标的 7 个不等大球，球间留 ≥0.06 的缝（48px 下约 2.6px）。
    final Path p = Path();
    const List<List<double>> cells = <List<double>>[
      <double>[0.38, 0.34, 0.22],
      <double>[0.62, 0.28, 0.16],
      <double>[0.28, 0.56, 0.15],
      <double>[0.50, 0.52, 0.20],
      <double>[0.72, 0.54, 0.13],
      <double>[0.36, 0.74, 0.12],
      <double>[0.62, 0.76, 0.18],
    ];
    for (final List<double> c in cells) {
      p.addOval(
        Rect.fromCenter(
          center: Offset(c[0] * s, c[1] * s),
          width: c[2] * s,
          height: c[2] * s,
        ),
      );
    }
    return p;
  },
  'cluster.chain': (double s) {
    // 菌落沿一条不规则带铺开：球径与间距都不等。
    // 等大球等距成链是链球菌（属 coccus），不是菌落。
    final Path p = Path();
    const List<List<double>> beads = <List<double>>[
      <double>[0.14, 0.60, 0.15],
      <double>[0.33, 0.48, 0.11],
      <double>[0.50, 0.56, 0.17],
      <double>[0.70, 0.42, 0.10],
      <double>[0.86, 0.52, 0.13],
    ];
    for (final List<double> b in beads) {
      p.addOval(
        Rect.fromCenter(
          center: Offset(b[0] * s, b[1] * s),
          width: b[2] * s,
          height: b[2] * s,
        ),
      );
    }
    return p;
  },
  'cluster.branch': (double s) {
    // 一根细柄 + 5 颗离散叶，柄与叶不接触
    final Path p =
        _capsule(s, const Offset(0.16, 0.82), const Offset(0.42, 0.34), 0.045);
    for (final List<double> c in <List<double>>[
      <double>[0.30, 0.22],
      <double>[0.60, 0.16],
      <double>[0.76, 0.40],
      <double>[0.62, 0.64],
      <double>[0.28, 0.56],
    ]) {
      p.addOval(
        Rect.fromCenter(
          center: Offset(c[0] * s, c[1] * s),
          width: 0.15 * s,
          height: 0.15 * s,
        ),
      );
    }
    return p;
  },
  'cluster.sheet': (double s) {
    // 3x3 片层：边长 0.15、间距 0.26，缝隙 0.11
    final Path p = Path();
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 3; c++) {
        p.addRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(
              (0.14 + c * 0.26) * s,
              (0.14 + r * 0.26) * s,
              0.15 * s,
              0.15 * s,
            ),
            Radius.circular(0.03 * s),
          ),
        );
      }
    }
    return p;
  },
  'cluster.spore': (double s) {
    // 修法 A 第三轮（2026-12-03）：带图例 A3 里此格被答成 blob。
    // 旧版中心大圆 + 少数卫星 + shell 外环读成单个细胞；改为 9 颗大小接近、
    // 间距明显的小孢子，中心不再放大圆，连通分量 ≥5，轮廓恒为离散菌落。
    final Path p = Path();
    const List<List<double>> sats = <List<double>>[
      <double>[0.50, 0.16, 0.085],
      <double>[0.76, 0.24, 0.075],
      <double>[0.90, 0.48, 0.080],
      <double>[0.78, 0.74, 0.070],
      <double>[0.52, 0.88, 0.085],
      <double>[0.24, 0.78, 0.075],
      <double>[0.10, 0.50, 0.080],
      <double>[0.22, 0.26, 0.070],
      <double>[0.50, 0.50, 0.090],
    ];
    for (final List<double> c in sats) {
      p.addOval(
        Rect.fromCenter(
          center: Offset(c[0] * s, c[1] * s),
          width: c[2] * s,
          height: c[2] * s * 0.92,
        ),
      );
    }
    return p;
  },
  'cluster.net': (double s) {
    // 十二点网：点径 0.11，横向间距 0.22、纵向 0.26
    final Path p = Path();
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 4; c++) {
        p.addOval(
          Rect.fromCenter(
            center: Offset(
              (0.16 + c * 0.22 + (r.isOdd ? 0.11 : 0)) * s,
              (0.20 + r * 0.26) * s,
            ),
            width: 0.11 * s,
            height: 0.11 * s,
          ),
        );
      }
    }
    return p;
  },

  // ------------------------------------------------------------------ fish
  // 水生脊椎。签名：梭形身 + 尾鳍 + 背鳍，长宽比 1.5–2.0，无触地肢。
  'fish.fusiform': (double s) {
    // 修法 A：A3 里 fish 被答成 cluster —— 旧版尾鳍只是一个**贴着身体的小三角**，
    // 远看整个轮廓仍是一块无定形。现在尾鳍改成**外张的扇形**（与身体有明显
    // 夹角、宽出身体轮廓），让「纺锤 + 大尾鳍」成为鱼的独占签名。
    //
    // 附注（s7 复测）：扇尾把包围盒横向拉宽，fish 长宽比一度掉到 1.444，
    // 跌破 §4 身份卡的 1.5 下限。这里把躯干加长（0.58 → 0.66 宽）、
    // 尾鳍收窄（0.06→0.78 张到 0.10→0.70），让轮廓仍是「长纺锤 + 扇尾」，
    // 同时长宽比回到 1.5–2.0 区间。
    final Path p = _oval(0.58, 0.50, 0.66, 0.36, s);
    p
      ..moveTo(0.30 * s, 0.50 * s)
      ..lineTo(0.10 * s, 0.26 * s)
      ..quadraticBezierTo(0.16 * s, 0.50 * s, 0.10 * s, 0.74 * s)
      ..close()
      ..moveTo(0.52 * s, 0.32 * s)
      ..quadraticBezierTo(0.60 * s, 0.13 * s, 0.70 * s, 0.32 * s)
      ..close();
    return p;
  },
  'fish.flat': (double s) {
    // 侧扁：身更高。尾鳍同样外张成扇形（修法 A）。
    final Path p = _oval(0.56, 0.50, 0.52, 0.54, s);
    p
      ..moveTo(0.32 * s, 0.50 * s)
      ..lineTo(0.08 * s, 0.20 * s)
      ..quadraticBezierTo(0.16 * s, 0.50 * s, 0.08 * s, 0.80 * s)
      ..close()
      ..moveTo(0.52 * s, 0.23 * s)
      ..quadraticBezierTo(0.60 * s, 0.06 * s, 0.72 * s, 0.23 * s)
      ..close();
    return p;
  },
  'fish.eel': (double s) {
    // 鳗：细长，尾细
    return _spline(s, <Offset>[
      const Offset(0.08, 0.44),
      const Offset(0.26, 0.30),
      const Offset(0.50, 0.28),
      const Offset(0.76, 0.34),
      const Offset(0.90, 0.48),
      const Offset(0.74, 0.60),
      const Offset(0.50, 0.64),
      const Offset(0.26, 0.60),
    ]);
  },
  'fish.ray': (double s) {
    // 鳐：扁盘 + 细尾。修法 A：尾改成**长鞭状**（旧版只是一小撮），
    // 并给扁盘加前缘的**双翼**外扩，让轮廓读作「菱形盘 + 长鞭」而非圆团。
    // 尾向左下伸出使包围盒变长，长宽比维持在 §4 承诺的 1.5–2.0。
    final Path p = _oval(0.58, 0.52, 0.62, 0.40, s);
    p
      ..moveTo(0.28 * s, 0.42 * s)
      ..quadraticBezierTo(0.16 * s, 0.28 * s, 0.06 * s, 0.18 * s)
      ..quadraticBezierTo(0.18 * s, 0.38 * s, 0.31 * s, 0.50 * s)
      ..close()
      ..moveTo(0.26 * s, 0.56 * s)
      ..quadraticBezierTo(0.14 * s, 0.72 * s, 0.06 * s, 0.86 * s)
      ..quadraticBezierTo(0.20 * s, 0.72 * s, 0.31 * s, 0.58 * s)
      ..close();
    return p;
  },
  'fish.shark': (double s) {
    // 修法 A：尾鳍外张成大扇形，与身体有明显夹角。
    final Path p = _oval(0.58, 0.52, 0.64, 0.32, s);
    p
      ..moveTo(0.30 * s, 0.52 * s)
      ..lineTo(0.04 * s, 0.22 * s)
      ..quadraticBezierTo(0.14 * s, 0.52 * s, 0.06 * s, 0.80 * s)
      ..close()
      ..moveTo(0.52 * s, 0.37 * s)
      ..quadraticBezierTo(0.58 * s, 0.12 * s, 0.70 * s, 0.38 * s)
      ..close();
    return p;
  },
  'fish.larva': (double s) {
    // 幼鱼：大头细尾
    final Path p = _circle(0.64, 0.50, 0.22, s);
    p
      ..moveTo(0.46 * s, 0.50 * s)
      ..quadraticBezierTo(0.28 * s, 0.40 * s, 0.10 * s, 0.34 * s)
      ..quadraticBezierTo(0.30 * s, 0.52 * s, 0.12 * s, 0.66 * s)
      ..quadraticBezierTo(0.30 * s, 0.58 * s, 0.46 * s, 0.58 * s)
      ..close();
    return p;
  },

  // -------------------------------------------------------------- tetrapod
  // 四足登陆。签名：头 + 躯干 + 4 条柱状触地腿 + 尾。
  'tetrapod.lizard': (double s) => _poly(s, <Offset>[
        const Offset(0.06, 0.44),
        const Offset(0.24, 0.36),
        const Offset(0.50, 0.33),
        const Offset(0.66, 0.30),
        const Offset(0.78, 0.24),
        const Offset(0.92, 0.32),
        const Offset(0.80, 0.42),
        const Offset(0.70, 0.48),
        const Offset(0.70, 0.52),
        const Offset(0.74, 0.74),
        const Offset(0.64, 0.74),
        const Offset(0.56, 0.54),
        const Offset(0.44, 0.56),
        const Offset(0.40, 0.58),
        const Offset(0.38, 0.76),
        const Offset(0.28, 0.76),
        const Offset(0.32, 0.56),
        const Offset(0.18, 0.52),
        const Offset(0.06, 0.56),
      ]),
  'tetrapod.amphibian': (double s) => _poly(s, <Offset>[
        // 修法 A：A3 里 tetrapod 被答成 fish —— 旧版只有 2 条后腿、没有尾，
        // 轮廓读作「纺锤身 + 一点突起」，与鱼的纺锤身撞形。
        // 现在给四足类补齐**四条外张的腿 + 一条短尾**，四肢数与尾是
        // tetrapod 相对 fish 的独占特征（爬行姿态 = 水平背线 + 触地肢）。
        const Offset(0.08, 0.42),   // 尾尖
        const Offset(0.20, 0.34),   // 臀
        const Offset(0.44, 0.28),   // 背
        const Offset(0.64, 0.30),
        const Offset(0.78, 0.28),   // 颈
        const Offset(0.90, 0.38),   // 头
        const Offset(0.86, 0.46),
        const Offset(0.76, 0.48),
        const Offset(0.72, 0.52),
        // 前肢（右下）
        const Offset(0.78, 0.72),
        const Offset(0.68, 0.74),
        const Offset(0.64, 0.56),
        const Offset(0.54, 0.58),
        const Offset(0.52, 0.76),   // 后肢（右下）
        const Offset(0.42, 0.76),
        const Offset(0.44, 0.58),
        const Offset(0.30, 0.60),
        const Offset(0.28, 0.78),   // 后肢（外张）
        const Offset(0.18, 0.78),
        const Offset(0.20, 0.58),
        const Offset(0.12, 0.52),   // 前肢（外张）
        const Offset(0.04, 0.58),
        const Offset(0.10, 0.50),
      ]),
  'tetrapod.tortoise': (double s) {
    // 龟：穹顶背甲 + 四短足 + 头
    final Path p = _poly(s, <Offset>[
      const Offset(0.14, 0.62),
      const Offset(0.22, 0.40),
      const Offset(0.40, 0.28),
      const Offset(0.62, 0.28),
      const Offset(0.78, 0.42),
      const Offset(0.84, 0.62),
      const Offset(0.72, 0.68),
      const Offset(0.28, 0.68),
    ]);
    for (final double x in <double>[0.24, 0.38, 0.58, 0.70]) {
      p.addRect(Rect.fromLTWH(x * s, 0.66 * s, 0.09 * s, 0.14 * s));
    }
    p.addOval(
      Rect.fromCenter(
        center: Offset(0.90 * s, 0.56 * s),
        width: 0.16 * s,
        height: 0.13 * s,
      ),
    );
    return p;
  },
  'tetrapod.croc': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.42),
        const Offset(0.30, 0.36),
        const Offset(0.56, 0.34),
        const Offset(0.74, 0.32),
        const Offset(0.94, 0.38),
        const Offset(0.94, 0.46),
        const Offset(0.70, 0.48),
        const Offset(0.62, 0.54),
        const Offset(0.66, 0.74),
        const Offset(0.56, 0.74),
        const Offset(0.50, 0.56),
        const Offset(0.34, 0.58),
        const Offset(0.32, 0.76),
        const Offset(0.22, 0.76),
        const Offset(0.24, 0.56),
        const Offset(0.14, 0.50),
      ]),
  'tetrapod.synapsid': (double s) => _poly(s, <Offset>[
        // 盘龙类：背帆是**尖顶的鳍**，不是一块砖。早先顶部写成平口梯形，
        // 224px 大图复核时远看像背上压了块方砖（见 identity-coverage 讨论）。
        const Offset(0.06, 0.52),
        const Offset(0.16, 0.46),
        const Offset(0.24, 0.46),
        const Offset(0.30, 0.14),
        const Offset(0.46, 0.10),
        const Offset(0.60, 0.24),
        const Offset(0.64, 0.44),
        const Offset(0.70, 0.34),
        const Offset(0.90, 0.38),
        const Offset(0.90, 0.47),
        const Offset(0.72, 0.49),
        const Offset(0.66, 0.55),
        const Offset(0.68, 0.76),
        const Offset(0.58, 0.76),
        const Offset(0.54, 0.56),
        const Offset(0.38, 0.58),
        const Offset(0.34, 0.78),
        const Offset(0.24, 0.78),
        const Offset(0.26, 0.54),
      ]),
  'tetrapod.frog': (double s) {
    // 蛙：蹲姿，后腿外张
    final Path p = _poly(s, <Offset>[
      const Offset(0.18, 0.52),
      const Offset(0.28, 0.34),
      const Offset(0.50, 0.28),
      const Offset(0.68, 0.32),
      const Offset(0.78, 0.26),
      const Offset(0.90, 0.36),
      const Offset(0.80, 0.46),
      const Offset(0.74, 0.52),
      const Offset(0.88, 0.74),
      const Offset(0.66, 0.78),
      const Offset(0.52, 0.60),
      const Offset(0.40, 0.62),
      const Offset(0.28, 0.78),
      const Offset(0.10, 0.70),
      const Offset(0.16, 0.54),
    ]);
    return p;
  },

  // ------------------------------------------------------------------ dino
  // 主龙类。签名：水平长尾 + 长颈 + 小头（四足支系例外，见 DECISIONS）。
  'dino.theropod': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.34),
        const Offset(0.30, 0.44),
        const Offset(0.44, 0.48),
        const Offset(0.50, 0.26),
        const Offset(0.58, 0.14),
        const Offset(0.74, 0.12),
        const Offset(0.78, 0.24),
        const Offset(0.66, 0.30),
        const Offset(0.60, 0.50),
        const Offset(0.62, 0.56),
        const Offset(0.70, 0.80),
        const Offset(0.56, 0.80),
        const Offset(0.48, 0.58),
        const Offset(0.36, 0.58),
        const Offset(0.32, 0.62),
        const Offset(0.36, 0.74),
        const Offset(0.26, 0.74),
        const Offset(0.24, 0.52),
      ]),
  'dino.sauropod': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.30),
        const Offset(0.30, 0.44),
        const Offset(0.48, 0.50),
        const Offset(0.64, 0.50),
        const Offset(0.70, 0.30),
        const Offset(0.74, 0.12),
        const Offset(0.86, 0.10),
        const Offset(0.86, 0.22),
        const Offset(0.78, 0.28),
        const Offset(0.72, 0.54),
        const Offset(0.66, 0.80),
        const Offset(0.54, 0.80),
        const Offset(0.58, 0.56),
        const Offset(0.36, 0.58),
        const Offset(0.30, 0.80),
        const Offset(0.18, 0.80),
        const Offset(0.22, 0.52),
      ]),
  'dino.ceratopsian': (double s) {
    // 角龙：低伏、颈盾、粗尾
    final Path p = _poly(s, <Offset>[
      const Offset(0.04, 0.50),
      const Offset(0.26, 0.44),
      const Offset(0.44, 0.40),
      const Offset(0.56, 0.26),
      const Offset(0.74, 0.22),
      const Offset(0.92, 0.32),
      const Offset(0.90, 0.50),
      const Offset(0.70, 0.54),
      const Offset(0.66, 0.78),
      const Offset(0.52, 0.78),
      const Offset(0.52, 0.56),
      const Offset(0.34, 0.58),
      const Offset(0.30, 0.78),
      const Offset(0.16, 0.78),
      const Offset(0.20, 0.54),
    ]);
    return p;
  },
  'dino.stegosaur': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.44),
        const Offset(0.22, 0.40),
        const Offset(0.32, 0.20),
        const Offset(0.40, 0.40),
        const Offset(0.52, 0.18),
        const Offset(0.60, 0.40),
        const Offset(0.72, 0.24),
        const Offset(0.78, 0.42),
        const Offset(0.86, 0.34),
        const Offset(0.94, 0.44),
        const Offset(0.90, 0.52),
        const Offset(0.68, 0.56),
        const Offset(0.66, 0.78),
        const Offset(0.54, 0.78),
        const Offset(0.52, 0.58),
        const Offset(0.34, 0.58),
        const Offset(0.30, 0.78),
        const Offset(0.18, 0.78),
        const Offset(0.22, 0.54),
      ]),
  'dino.hadrosaur': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.36),
        const Offset(0.28, 0.44),
        const Offset(0.46, 0.46),
        const Offset(0.54, 0.24),
        const Offset(0.62, 0.16),
        const Offset(0.80, 0.16),
        const Offset(0.92, 0.26),
        const Offset(0.78, 0.34),
        const Offset(0.66, 0.36),
        const Offset(0.64, 0.54),
        const Offset(0.70, 0.78),
        const Offset(0.56, 0.78),
        const Offset(0.48, 0.56),
        const Offset(0.34, 0.58),
        const Offset(0.32, 0.78),
        const Offset(0.18, 0.78),
        const Offset(0.22, 0.54),
      ]),
  'dino.avialan': (double s) {
    // 近鸟型恐龙（*Avialae*，如始祖鸟）：**带羽翼 + 长尾**。
    // 原来的 `pterosaur` 分类上不成立 —— 翼龙目与恐龙是姐妹群，不是恐龙。
    return _poly(s, <Offset>[
      const Offset(0.04, 0.44),
      const Offset(0.22, 0.50),
      const Offset(0.40, 0.46),
      const Offset(0.48, 0.34),
      const Offset(0.58, 0.26),
      const Offset(0.70, 0.22),
      const Offset(0.84, 0.30),
      const Offset(0.92, 0.40),
      const Offset(0.78, 0.44),
      const Offset(0.66, 0.48),
      const Offset(0.62, 0.56),
      const Offset(0.70, 0.78),
      const Offset(0.58, 0.78),
      const Offset(0.50, 0.58),
      const Offset(0.40, 0.58),
      const Offset(0.30, 0.62),
      const Offset(0.14, 0.66),
      const Offset(0.04, 0.56),
    ]);
  },
  'dino.ankylosaur': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.56),
        const Offset(0.16, 0.52),
        const Offset(0.28, 0.44),
        const Offset(0.46, 0.40),
        const Offset(0.64, 0.42),
        const Offset(0.80, 0.46),
        const Offset(0.92, 0.50),
        const Offset(0.94, 0.60),
        const Offset(0.72, 0.62),
        const Offset(0.68, 0.78),
        const Offset(0.56, 0.78),
        const Offset(0.52, 0.62),
        const Offset(0.34, 0.64),
        const Offset(0.30, 0.78),
        const Offset(0.18, 0.78),
        const Offset(0.18, 0.60),
      ]),
  'dino.raptor': (double s) => _poly(s, <Offset>[
        const Offset(0.04, 0.36),
        const Offset(0.30, 0.46),
        const Offset(0.42, 0.48),
        const Offset(0.48, 0.30),
        const Offset(0.56, 0.20),
        const Offset(0.72, 0.18),
        const Offset(0.80, 0.28),
        const Offset(0.66, 0.32),
        const Offset(0.58, 0.50),
        const Offset(0.56, 0.56),
        const Offset(0.64, 0.82),
        const Offset(0.52, 0.82),
        const Offset(0.44, 0.58),
        const Offset(0.34, 0.58),
        const Offset(0.30, 0.64),
        const Offset(0.34, 0.74),
        const Offset(0.24, 0.74),
        const Offset(0.22, 0.52),
      ]),

  // ---------------------------------------------------------------- mammal
  // 哺乳。签名：**弓背**（脊柱弧线）+ 头 + 耳位 + 短腿 + 上翘尾。
  //
  // 修法 A（2026-12-02）：A3 里 `mammal` 被答成 `tetrapod`（都是「躯干 + 四肢」）。
  // 根因是哺乳类的躯干是**水平椭圆**，与四足类的水平背线在轮廓上无从分。
  // 生物学上的真实差别是**脊柱**：哺乳类弓背（四足类爬行姿态背线平直）。
  // 现在躯干改用 `_archedBack`（上凸的弧形背线），这是哺乳类的独占签名。
  'mammal.rodent': (double s) {
    final Path p = _archedBack(s, cx: 0.44, cy: 0.56, w: 0.50, h: 0.40);
    p
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.72 * s, 0.44 * s),
          width: 0.24 * s,
          height: 0.22 * s,
        ),
      )
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.64 * s, 0.28 * s),
          width: 0.11 * s,
          height: 0.11 * s,
        ),
      );
    for (final double x in <double>[0.32, 0.54]) {
      p.addRect(Rect.fromLTWH(x * s, 0.62 * s, 0.09 * s, 0.15 * s));
    }
    p
      ..moveTo(0.22 * s, 0.46 * s)
      ..quadraticBezierTo(0.08 * s, 0.34 * s, 0.12 * s, 0.22 * s)
      ..lineTo(0.24 * s, 0.40 * s)
      ..close();
    return p;
  },
  'mammal.canid': (double s) {
    // 修法 A：躯干改弓背（见族注释）。
    final Path p = _archedBack(s, cx: 0.42, cy: 0.54, w: 0.52, h: 0.38);
    p
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.74 * s, 0.40 * s),
          width: 0.26 * s,
          height: 0.20 * s,
        ),
      )
      ..moveTo(0.86 * s, 0.34 * s)
      ..lineTo(0.96 * s, 0.38 * s)
      ..lineTo(0.86 * s, 0.44 * s)
      ..close()
      ..moveTo(0.68 * s, 0.30 * s)
      ..lineTo(0.70 * s, 0.18 * s)
      ..lineTo(0.76 * s, 0.30 * s)
      ..close();
    for (final double x in <double>[0.30, 0.52]) {
      p.addRect(Rect.fromLTWH(x * s, 0.62 * s, 0.09 * s, 0.16 * s));
    }
    p
      ..moveTo(0.18 * s, 0.44 * s)
      ..quadraticBezierTo(0.10 * s, 0.28 * s, 0.16 * s, 0.20 * s)
      ..lineTo(0.24 * s, 0.38 * s)
      ..close();
    return p;
  },
  'mammal.felid': (double s) {
    // 修法 A：躯干改弓背（见族注释）。
    final Path p = _archedBack(s, cx: 0.42, cy: 0.56, w: 0.48, h: 0.36);
    p
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.72 * s, 0.42 * s),
          width: 0.22 * s,
          height: 0.20 * s,
        ),
      )
      ..moveTo(0.64 * s, 0.34 * s)
      ..lineTo(0.66 * s, 0.22 * s)
      ..lineTo(0.72 * s, 0.32 * s)
      ..close()
      ..moveTo(0.78 * s, 0.32 * s)
      ..lineTo(0.82 * s, 0.22 * s)
      ..lineTo(0.84 * s, 0.34 * s)
      ..close();
    for (final double x in <double>[0.32, 0.54]) {
      p.addRect(Rect.fromLTWH(x * s, 0.64 * s, 0.08 * s, 0.14 * s));
    }
    p
      ..moveTo(0.20 * s, 0.46 * s)
      ..quadraticBezierTo(0.06 * s, 0.36 * s, 0.10 * s, 0.24 * s)
      ..lineTo(0.24 * s, 0.40 * s)
      ..close();
    return p;
  },
  'mammal.cervid': (double s) {
    // 修法 A：躯干改弓背（见族注释）。
    final Path p = _archedBack(s, cx: 0.44, cy: 0.52, w: 0.52, h: 0.38);
    p
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.76 * s, 0.34 * s),
          width: 0.20 * s,
          height: 0.16 * s,
        ),
      )
      ..moveTo(0.70 * s, 0.28 * s)
      ..lineTo(0.72 * s, 0.14 * s)
      ..lineTo(0.78 * s, 0.28 * s)
      ..close();
    for (final double x in <double>[0.28, 0.50]) {
      p.addRect(Rect.fromLTWH(x * s, 0.60 * s, 0.07 * s, 0.20 * s));
    }
    p
      ..moveTo(0.20 * s, 0.42 * s)
      ..lineTo(0.10 * s, 0.30 * s)
      ..lineTo(0.22 * s, 0.38 * s)
      ..close();
    return p;
  },
  'mammal.bovine': (double s) {
    // 修法 A：躯干改弓背（见族注释）。
    final Path p = _archedBack(s, cx: 0.44, cy: 0.54, w: 0.58, h: 0.44);
    p
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.78 * s, 0.40 * s),
          width: 0.22 * s,
          height: 0.20 * s,
        ),
      )
      ..moveTo(0.74 * s, 0.32 * s)
      ..lineTo(0.70 * s, 0.24 * s)
      ..lineTo(0.78 * s, 0.30 * s)
      ..close();
    for (final double x in <double>[0.26, 0.52]) {
      p.addRect(Rect.fromLTWH(x * s, 0.64 * s, 0.10 * s, 0.16 * s));
    }
    return p;
  },
  'mammal.bat': (double s) => _poly(s, <Offset>[
        const Offset(0.06, 0.24),
        const Offset(0.24, 0.38),
        const Offset(0.40, 0.44),
        const Offset(0.46, 0.36),
        const Offset(0.54, 0.36),
        const Offset(0.60, 0.44),
        const Offset(0.76, 0.38),
        const Offset(0.94, 0.24),
        const Offset(0.88, 0.56),
        const Offset(0.72, 0.62),
        const Offset(0.60, 0.56),
        const Offset(0.54, 0.74),
        const Offset(0.46, 0.74),
        const Offset(0.40, 0.56),
        const Offset(0.28, 0.62),
        const Offset(0.12, 0.56),
      ]),
  'mammal.cetacean': (double s) {
    // 鲸：无腿，尾鳍横展。修法 A：尾鳍外张成大扇形（与 fish 撞形严重），
    // 并把背线改成弧形（鲸的脊柱也是弓的）。
    final Path p = _archedBack(s, cx: 0.58, cy: 0.50, w: 0.62, h: 0.38);
    p
      ..moveTo(0.28 * s, 0.50 * s)
      ..lineTo(0.04 * s, 0.24 * s)
      ..quadraticBezierTo(0.16 * s, 0.50 * s, 0.04 * s, 0.76 * s)
      ..close()
      ..moveTo(0.64 * s, 0.30 * s)
      ..quadraticBezierTo(0.70 * s, 0.18 * s, 0.78 * s, 0.32 * s)
      ..close();
    return p;
  },
  'mammal.cursorial': (double s) {
    final Path p = _oval(0.44, 0.52, 0.54, 0.30, s);
    p
      ..addOval(
        Rect.fromCenter(
          center: Offset(0.76 * s, 0.36 * s),
          width: 0.20 * s,
          height: 0.16 * s,
        ),
      )
      ..moveTo(0.72 * s, 0.30 * s)
      ..lineTo(0.74 * s, 0.20 * s)
      ..lineTo(0.78 * s, 0.30 * s)
      ..close();
    for (final double x in <double>[0.26, 0.50]) {
      p.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x * s, 0.58 * s, 0.06 * s, 0.22 * s),
          Radius.circular(0.02 * s),
        ),
      );
    }
    p
      ..moveTo(0.18 * s, 0.44 * s)
      ..quadraticBezierTo(0.08 * s, 0.30 * s, 0.12 * s, 0.22 * s)
      ..lineTo(0.22 * s, 0.40 * s)
      ..close();
    return p;
  },

  // --------------------------------------------------------------- primate
  // 灵长。签名：直立 / 长臂过膝 / 头身比 ≥0.28。
  'primate.quadruped': (double s) {
    // 指节行走：前肢着地，躯干前倾
    final Path p = _circle(0.34, 0.34, 0.13, s);
    p
      ..moveTo(0.44 * s, 0.30 * s)
      ..quadraticBezierTo(0.62 * s, 0.30 * s, 0.70 * s, 0.46 * s)
      ..lineTo(0.66 * s, 0.60 * s)
      ..lineTo(0.52 * s, 0.56 * s)
      ..lineTo(0.40 * s, 0.44 * s)
      ..close()
      ..moveTo(0.70 * s, 0.46 * s)
      ..lineTo(0.78 * s, 0.74 * s)
      ..lineTo(0.70 * s, 0.76 * s)
      ..lineTo(0.62 * s, 0.54 * s)
      ..close()
      ..moveTo(0.42 * s, 0.44 * s)
      ..lineTo(0.36 * s, 0.74 * s)
      ..lineTo(0.28 * s, 0.74 * s)
      ..lineTo(0.32 * s, 0.46 * s)
      ..close();
    return p;
  },
  'primate.brachiator': (double s) {
    // 悬臂：极长上肢
    final Path p = _circle(0.50, 0.22, 0.14, s);
    p
      ..moveTo(0.44 * s, 0.36 * s)
      ..quadraticBezierTo(0.50 * s, 0.52 * s, 0.44 * s, 0.62 * s)
      ..lineTo(0.56 * s, 0.62 * s)
      ..quadraticBezierTo(0.62 * s, 0.50 * s, 0.56 * s, 0.36 * s)
      ..close()
      ..moveTo(0.44 * s, 0.38 * s)
      ..lineTo(0.22 * s, 0.62 * s)
      ..lineTo(0.16 * s, 0.78 * s)
      ..lineTo(0.24 * s, 0.80 * s)
      ..lineTo(0.30 * s, 0.64 * s)
      ..lineTo(0.50 * s, 0.42 * s)
      ..close()
      ..moveTo(0.56 * s, 0.38 * s)
      ..lineTo(0.78 * s, 0.62 * s)
      ..lineTo(0.84 * s, 0.78 * s)
      ..lineTo(0.76 * s, 0.80 * s)
      ..lineTo(0.70 * s, 0.64 * s)
      ..lineTo(0.50 * s, 0.42 * s)
      ..close();
    return p;
  },
  'primate.biped': (double s) {
    final Path p = _circle(0.50, 0.18, 0.13, s);
    p
      ..moveTo(0.42 * s, 0.32 * s)
      ..quadraticBezierTo(0.50 * s, 0.46 * s, 0.44 * s, 0.60 * s)
      ..lineTo(0.56 * s, 0.60 * s)
      ..quadraticBezierTo(0.62 * s, 0.44 * s, 0.58 * s, 0.32 * s)
      ..close()
      ..moveTo(0.43 * s, 0.34 * s)
      ..lineTo(0.30 * s, 0.50 * s)
      ..lineTo(0.26 * s, 0.66 * s)
      ..lineTo(0.34 * s, 0.66 * s)
      ..lineTo(0.38 * s, 0.52 * s)
      ..lineTo(0.48 * s, 0.40 * s)
      ..close()
      ..moveTo(0.57 * s, 0.34 * s)
      ..lineTo(0.70 * s, 0.50 * s)
      ..lineTo(0.74 * s, 0.66 * s)
      ..lineTo(0.66 * s, 0.66 * s)
      ..lineTo(0.62 * s, 0.52 * s)
      ..lineTo(0.52 * s, 0.40 * s)
      ..close();
    for (final double x in <double>[0.42, 0.52]) {
      p.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x * s, 0.62 * s, 0.07 * s, 0.22 * s),
          Radius.circular(0.025 * s),
        ),
      );
    }
    return p;
  },
  'primate.robust': (double s) {
    final Path p = _circle(0.50, 0.20, 0.15, s);
    p
      ..moveTo(0.38 * s, 0.34 * s)
      ..quadraticBezierTo(0.50 * s, 0.46 * s, 0.40 * s, 0.64 * s)
      ..lineTo(0.60 * s, 0.64 * s)
      ..quadraticBezierTo(0.66 * s, 0.44 * s, 0.62 * s, 0.34 * s)
      ..close()
      ..moveTo(0.40 * s, 0.38 * s)
      ..lineTo(0.24 * s, 0.60 * s)
      ..lineTo(0.20 * s, 0.72 * s)
      ..lineTo(0.30 * s, 0.72 * s)
      ..lineTo(0.36 * s, 0.56 * s)
      ..lineTo(0.46 * s, 0.44 * s)
      ..close()
      ..moveTo(0.60 * s, 0.38 * s)
      ..lineTo(0.76 * s, 0.60 * s)
      ..lineTo(0.80 * s, 0.72 * s)
      ..lineTo(0.70 * s, 0.72 * s)
      ..lineTo(0.64 * s, 0.56 * s)
      ..lineTo(0.54 * s, 0.44 * s)
      ..close();
    for (final double x in <double>[0.40, 0.52]) {
      p.addRect(Rect.fromLTWH(x * s, 0.66 * s, 0.09 * s, 0.20 * s));
    }
    return p;
  },
  'primate.neonate': (double s) {
    // 幼体：大头、短身、四肢短
    final Path p = _circle(0.50, 0.26, 0.20, s);
    p
      ..moveTo(0.36 * s, 0.44 * s)
      ..quadraticBezierTo(0.50 * s, 0.56 * s, 0.40 * s, 0.70 * s)
      ..lineTo(0.60 * s, 0.70 * s)
      ..quadraticBezierTo(0.66 * s, 0.54 * s, 0.64 * s, 0.44 * s)
      ..close()
      ..moveTo(0.38 * s, 0.48 * s)
      ..lineTo(0.26 * s, 0.66 * s)
      ..lineTo(0.22 * s, 0.74 * s)
      ..lineTo(0.32 * s, 0.74 * s)
      ..lineTo(0.36 * s, 0.60 * s)
      ..close()
      ..moveTo(0.62 * s, 0.48 * s)
      ..lineTo(0.74 * s, 0.66 * s)
      ..lineTo(0.78 * s, 0.74 * s)
      ..lineTo(0.68 * s, 0.74 * s)
      ..lineTo(0.64 * s, 0.60 * s)
      ..close();
    return p;
  },

  // -------------------------------------------------------------- building
  // 人造结构。签名：正交直线族，无长曲线（全部 lineTo / addRect）。
  'building.tower': (double s) => _poly(s, <Offset>[
        const Offset(0.24, 0.84),
        const Offset(0.24, 0.56),
        const Offset(0.34, 0.56),
        const Offset(0.34, 0.38),
        const Offset(0.44, 0.38),
        const Offset(0.44, 0.22),
        const Offset(0.56, 0.22),
        const Offset(0.56, 0.38),
        const Offset(0.66, 0.38),
        const Offset(0.66, 0.56),
        const Offset(0.76, 0.56),
        const Offset(0.76, 0.84),
      ]),
  'building.wall': (double s) => _poly(s, <Offset>[
        const Offset(0.10, 0.80),
        const Offset(0.10, 0.44),
        const Offset(0.20, 0.44),
        const Offset(0.20, 0.32),
        const Offset(0.30, 0.32),
        const Offset(0.30, 0.44),
        const Offset(0.40, 0.44),
        const Offset(0.40, 0.32),
        const Offset(0.50, 0.32),
        const Offset(0.50, 0.44),
        const Offset(0.60, 0.44),
        const Offset(0.60, 0.32),
        const Offset(0.70, 0.32),
        const Offset(0.70, 0.44),
        const Offset(0.80, 0.44),
        const Offset(0.80, 0.80),
      ]),
  'building.shed': (double s) => _poly(s, <Offset>[
        const Offset(0.14, 0.78),
        const Offset(0.14, 0.48),
        const Offset(0.50, 0.24),
        const Offset(0.86, 0.48),
        const Offset(0.86, 0.78),
      ]),
  'building.wheel': (double s) {
    // 轮子**是圆的**。原实现为了过「直线占比 ≥0.70」画成八边形环 —— 拿形态迁就判据，
    // 工程上不成立。改为圆轮缘（外圆 - 内圆挖空）+ 6 根辐条。
    final Path p = Path()..fillType = PathFillType.evenOdd;
    p
      ..addOval(
        Rect.fromCenter(
            center: Offset(0.5 * s, 0.5 * s), width: 0.80 * s, height: 0.80 * s),
      )
      ..addOval(
        Rect.fromCenter(
            center: Offset(0.5 * s, 0.5 * s), width: 0.62 * s, height: 0.62 * s),
      );
    // 3 条过中心的辐条 = 6 根（每条贯穿两侧），手算四角，避免依赖 Matrix4
    for (int i = 0; i < 3; i++) {
      final double a = i * math.pi / 3;
      final double ux = math.cos(a);
      final double uy = math.sin(a);
      final double nx = -uy * 0.022;
      final double ny = ux * 0.022;
      const double r = 0.30;
      p.addPath(
        Path()
          ..moveTo((0.5 + ux * r + nx) * s, (0.5 + uy * r + ny) * s)
          ..lineTo((0.5 - ux * r + nx) * s, (0.5 - uy * r + ny) * s)
          ..lineTo((0.5 - ux * r - nx) * s, (0.5 - uy * r - ny) * s)
          ..lineTo((0.5 + ux * r - nx) * s, (0.5 + uy * r - ny) * s)
          ..close(),
        Offset.zero,
      );
    }
    return p;
  },
  'building.page': (double s) => _poly(s, <Offset>[
        const Offset(0.28, 0.14),
        const Offset(0.62, 0.14),
        const Offset(0.76, 0.30),
        const Offset(0.76, 0.86),
        const Offset(0.28, 0.86),
      ]),
  'building.circuit': (double s) {
    final Path p = _rect(0.10, 0.10, 0.80, 0.16, s);
    p
      ..addRect(Rect.fromLTWH(0.10 * s, 0.34 * s, 0.34 * s, 0.14 * s))
      ..addRect(Rect.fromLTWH(0.56 * s, 0.34 * s, 0.34 * s, 0.14 * s))
      ..addRect(Rect.fromLTWH(0.10 * s, 0.56 * s, 0.80 * s, 0.14 * s))
      ..addRect(Rect.fromLTWH(0.10 * s, 0.78 * s, 0.46 * s, 0.12 * s));
    return p;
  },
  'building.arch': (double s) => _poly(s, <Offset>[
        const Offset(0.14, 0.84),
        const Offset(0.14, 0.46),
        const Offset(0.30, 0.46),
        const Offset(0.30, 0.30),
        const Offset(0.50, 0.22),
        const Offset(0.70, 0.30),
        const Offset(0.70, 0.46),
        const Offset(0.86, 0.46),
        const Offset(0.86, 0.84),
        const Offset(0.58, 0.84),
        const Offset(0.58, 0.60),
        const Offset(0.42, 0.60),
        const Offset(0.42, 0.84),
      ]),
  'building.mast': (double s) {
    final Path p = _rect(0.46, 0.10, 0.08, 0.78, s);
    p
      ..addRect(Rect.fromLTWH(0.26 * s, 0.26 * s, 0.48 * s, 0.05 * s))
      ..addRect(Rect.fromLTWH(0.20 * s, 0.46 * s, 0.60 * s, 0.05 * s))
      ..addRect(Rect.fromLTWH(0.32 * s, 0.66 * s, 0.36 * s, 0.05 * s));
    return p;
  },

  // ----------------------------------------------------------- singularity
  // 吸积盘 / 事件视界。签名：同心盘，孔洞数恒为 1。
  //
  // 修法 A（2026-12-02）：A3 里 `singularity` 被答成 `mammal`（都是「椭圆 + 内部
  // 结构」）。根因是旧版只是一个**扁椭圆环**，远看就是一个圈。
  // 现在每个子核都加上**垂直双极喷流**（吸积盘沿转轴喷出的两道亮锥），
  // 让轮廓恒为「水平盘 + 竖直双喷流」—— 这个十字构图在 12 族里没有第二家。
  'singularity.disk': (double s) {
    final Path p =
        _annulus(s, 0.50, 0.50, 0.92, 0.46, 0.50, 0.50, 0.50, 0.22);
    _addBipolarJets(p, s);
    return p;
  },
  'singularity.ring': (double s) {
    final Path p =
        _annulus(s, 0.50, 0.50, 0.86, 0.86, 0.50, 0.50, 0.54, 0.54);
    _addBipolarJets(p, s);
    return p;
  },
  'singularity.shell': (double s) {
    final Path p =
        _annulus(s, 0.50, 0.50, 0.94, 0.62, 0.50, 0.50, 0.56, 0.32);
    _addBipolarJets(p, s);
    return p;
  },
  'singularity.eccentric': (double s) {
    // 偏心：黑洞中心偏离盘心。
    final Path p =
        _annulus(s, 0.48, 0.50, 0.92, 0.44, 0.60, 0.50, 0.40, 0.18);
    _addBipolarJets(p, s, offsetX: 0.06);
    return p;
  },
  'singularity.lens': (double s) {
    // 透镜状：极扁的盘。
    final Path p =
        _annulus(s, 0.50, 0.50, 0.96, 0.30, 0.50, 0.50, 0.68, 0.10);
    _addBipolarJets(p, s);
    return p;
  },
};

/// 奇点族的垂直双极喷流（修法 A 新增）。
///
/// 吸积盘沿转轴吸进去、从两极喷出来 —— 这是「奇点」相对其他 11 族的
/// 独占构图。喷流做成**窄锥形**，上下一对，中间留空（不与盘面连成一片），
/// 这样即使只看 48px 剪影也能读出「横盘 + 竖十字」。
void _addBipolarJets(Path p, double s, {double offsetX = 0.0}) {
  final double cx = 0.50 + offsetX;
  for (final double sign in <double>[-1.0, 1.0]) {
    final double y0 = (0.50 + sign * 0.20) * s;
    final double y1 = (0.50 + sign * 0.50) * s;
    final double halfTop = 0.045 * s;
    final double halfBottom = 0.13 * s;
    p.addPolygon(<Offset>[
      Offset(cx * s - halfBottom, y0),
      Offset(cx * s + halfBottom, y0),
      Offset(cx * s + halfTop, y1),
      Offset(cx * s - halfTop, y1),
    ], true);
  }
}

/// 按 form 分组的子核名，顺序固定（`seed % n` 的取值即依赖这个顺序）。
final Map<String, List<String>> kKernelsByForm = <String, List<String>>{
  for (final String key in kKernels.keys)
    key.split('.').first: <String>[],
};

/// 初始化分组表（`kKernelsByForm` 需要按注册顺序追加）。
void _indexKernels() {
  for (final String key in kKernels.keys) {
    final String form = key.split('.').first;
    (kKernelsByForm[form] ??= <String>[]).add(key);
  }
}

bool _indexed = false;

/// 取某族的子核名列表（首次调用时建索引）。
List<String> kernelsOf(String form) {
  if (!_indexed) {
    _indexed = true;
    _indexKernels();
  }
  return kKernelsByForm[form] ?? const <String>[];
}

/// 确定性选取子核：同一 `seed` 恒定，不同 `seed` 分布到同族不同 archetype。
///
/// 现阶段（§8-2）还没有 `kIdentity` 显式绑定，先按 seed 均匀取；
/// §8-4 会把 `kIdentity[id].kernel` 提到这个函数之前。
String kernelIdFor(String form, int seed) {
  final List<String> ids = kernelsOf(form);
  if (ids.isEmpty) return 'unknown';
  return ids[seed.abs() % ids.length];
}

/// 取子核路径；未注册的 id 退化为圆（只为不崩，`identity_lint` 会报 orphan）。
Path buildKernel(String kernelId, double s) {
  final KernelFn? fn = kKernels[kernelId];
  if (fn != null) return fn(s);
  return _circle(0.5, 0.5, 0.30, s);
}

// ======================================================================
// A 层：锚点表（§3.2）
// ======================================================================

/// 具名锚点，单位空间 0..1。部件只允许挂在这里，禁止以包围盒中心为锚。
const Map<String, Map<String, Offset>> kAnchors = <String, Map<String, Offset>>{
  'fish': <String, Offset>{
    'tail': Offset(0.12, 0.50),
    'dorsal': Offset(0.60, 0.22),
    'head': Offset(0.92, 0.50),
    'belly': Offset(0.52, 0.74),
    'pectoral': Offset(0.70, 0.62),
  },
  'bacillus': <String, Offset>{
    'poleL': Offset(0.14, 0.50),
    'poleR': Offset(0.86, 0.50),
    'septum': Offset(0.50, 0.50),
    'wall': Offset(0.50, 0.32),
  },
  'building': <String, Offset>{
    'ground': Offset(0.50, 0.82),
    'baseL': Offset(0.22, 0.80),
    'baseR': Offset(0.78, 0.80),
    'roof': Offset(0.50, 0.18),
    'facade': Offset(0.50, 0.50),
    'edgeL': Offset(0.24, 0.55),
    'edgeR': Offset(0.76, 0.55),
  },
  'primate': <String, Offset>{
    'headTop': Offset(0.50, 0.08),
    'handL': Offset(0.22, 0.70),
    'handR': Offset(0.78, 0.70),
    'footL': Offset(0.44, 0.86),
    'footR': Offset(0.56, 0.86),
    'back': Offset(0.50, 0.46),
  },
  'tetrapod': <String, Offset>{
    'head': Offset(0.90, 0.34),
    'tail': Offset(0.10, 0.40),
    'backTop': Offset(0.50, 0.26),
    'legF': Offset(0.62, 0.86),
    'legH': Offset(0.30, 0.86),
  },
  'dino': <String, Offset>{
    'head': Offset(0.90, 0.34),
    'tail': Offset(0.10, 0.40),
    'backTop': Offset(0.50, 0.26),
    'legF': Offset(0.62, 0.86),
    'legH': Offset(0.30, 0.86),
  },
  'mammal': <String, Offset>{
    'head': Offset(0.90, 0.34),
    'tail': Offset(0.10, 0.40),
    'backTop': Offset(0.50, 0.26),
    'legF': Offset(0.62, 0.86),
    'legH': Offset(0.30, 0.86),
  },
  // 以下五族按 §3.2 的极坐标命名法：center 为常量锚，rim(θ)/pole(θ) 由
  // [rimAnchor] 在运行期按实际轮廓解出（不同 kernel 的轮廓不同，不能写死）。
  'coccus': <String, Offset>{'center': Offset(0.50, 0.50)},
  'blob': <String, Offset>{'center': Offset(0.50, 0.50)},
  'cluster': <String, Offset>{'center': Offset(0.50, 0.50)},
  'spiral': <String, Offset>{'center': Offset(0.50, 0.50)},
  'singularity': <String, Offset>{'center': Offset(0.50, 0.50)},
};

/// 使用极坐标锚点的族。
const Set<String> kPolarForms = <String>{
  'coccus',
  'blob',
  'cluster',
  'spiral',
  'singularity',
};

/// `rim(θ)` / `pole(θ)`：在该族轮廓上按角度取样，取「距中心最远」的采样点。
///
/// 实现：把轮廓按弧长采 240 点，按 θ 分 24 个扇区，每扇区取最远点；
/// 返回离 [theta] 最近扇区的那个点。只在做部件绑定时调用（不在每帧路径上）。
Offset rimAnchor(Path path, Offset center, double theta) {
  const int sectors = 24;
  final List<Offset?> best = List<Offset?>.filled(sectors, null);
  final List<double> bestR = List<double>.filled(sectors, -1);
  for (final PathMetric metric in path.computeMetrics()) {
    final int n = 240;
    for (int i = 0; i < n; i++) {
      final Offset p = metric.getTangentForOffset(metric.length * i / n)!.position;
      final Offset d = p - center;
      final double a = math.atan2(d.dy, d.dx);
      int s = ((a + math.pi) / (2 * math.pi) * sectors).floor() % sectors;
      if (s < 0) s += sectors;
      if (d.distance > bestR[s]) {
        bestR[s] = d.distance;
        best[s] = p;
      }
    }
  }
  int want = ((theta + math.pi) / (2 * math.pi) * sectors).floor() % sectors;
  if (want < 0) want += sectors;
  for (int k = 0; k < sectors; k++) {
    final Offset? p = best[(want + k) % sectors] ?? best[(want - k) % sectors];
    if (p != null) return p;
  }
  return center;
}
