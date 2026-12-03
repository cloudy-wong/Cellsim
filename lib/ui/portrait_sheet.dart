/// U7 取证页：把一种 `form` 的肖像单独放大画出来，供 `--dart-define=SHOT_PATH` 截图。
///
/// 只用于验收，不在正式游戏流程里出现（由 main.dart 的 `SHOT_SCREEN=portrait:<form>` 触发）。
/// 取材自内容表本身（而非临时拼一个 visual）：截图里看到的形状就是玩家实际会看到的形状。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../painting/cell_portrait.dart';
import '../painting/identity_binding.dart';
import '../painting/identity_parts.dart';
import '../theme/tokens.dart';

class PortraitSheet extends StatelessWidget {
  const PortraitSheet({
    super.key,
    required this.content,
    required this.tokens,
    required this.form,
  });

  final ContentBundle content;
  final Tokens tokens;
  final PortraitForm form;

  /// 在内容里找一个使用该 form 的条目；找不到返回 null（由调用方画空态）。
  _Sample? _sample() {
    for (final Generator g in content.generators) {
      if (g.visual.form == form) {
        return _Sample(id: g.id, name: g.name, visual: g.visual);
      }
    }
    for (final Node n in content.nodes) {
      if (n.visual.form == form) {
        return _Sample(id: n.id, name: n.name, visual: n.visual);
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final Tokens t = tokens;
    final _Sample? s = _sample();

    return Scaffold(
      backgroundColor: t.bg,
      body: Center(
        child: s == null
            ? Text(
                '内容里没有 form=$form 的条目',
                style: t.styles['title']!.copyWith(color: t.danger),
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    'portrait · ${form.name}',
                    style: t.numeric(t.styles['label']!).copyWith(
                      color: t.textDisabled,
                      letterSpacing: 1.6,
                    ),
                  ),
                  const SizedBox(height: 18),
                  // 主图：360dp，八层全开（含 L7 外发光）
                  CellPortrait(
                    id: s.id,
                    visual: s.visual,
                    size: 360,
                    time: 0.9,
                    lod: PortraitLod.high,
                  ),
                  const SizedBox(height: 22),
                  Text(
                    s.name,
                    style: t.styles['headline']!.copyWith(color: t.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${s.id} · size ${s.visual.size.toStringAsFixed(2)} · '
                    '${s.visual.motion.name}',
                    style: t.numeric(t.styles['label']!).copyWith(
                      color: t.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'organs: ${s.visual.organs.isEmpty ? '—' : s.visual.organs.map((OrganKind o) => o.name).join(' / ')}'
                    '   ornament: ${s.visual.ornament.name}',
                    style: t.numeric(t.styles['label']!).copyWith(
                      color: t.textDisabled,
                    ),
                  ),
                  const SizedBox(height: 18),
                  // 三档缩放：同一参数组合在小尺寸下不应糊成纯色圆
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      for (final double sz in <double>[160, 96, 64])
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: CellPortrait(
                            id: s.id,
                            visual: s.visual,
                            size: sz,
                            time: 0.9,
                            lod: sz >= 96
                                ? PortraitLod.high
                                : PortraitLod.medium,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class _Sample {
  const _Sample({required this.id, required this.name, required this.visual});
  final String id;
  final String name;
  final PortraitVisual visual;
}

// ======================================================================
// identity 审计取证页（docs/PROMPT-IDENTITY-2D.md §7 前置）
// ======================================================================

/// 把每族全部实体画成**纯平涂剪影**的取证网格，并落一份几何清单（manifest）。
///
/// 与 [PortraitSheet] 的三点不同，都是为了「可机械判定」：
///   1. 不画文字、不画渐变、不画发光、不画细胞器 —— 只有 K 层 fill + 1.2px stroke，
///      于是 PNG 按背景二值化后就是一张干净的剪影掩膜；
///   2. 网格几何由本文件算出并写进 `<name>.json`，`tools/silhouette_audit.py`
///      直接读清单取每格矩形，不靠猜像素坐标；
///   3. 同一份输入每次都得到同一张图（排序按 id，seed 由 id 派生）。
///
/// 触发方式：`SHOT_SCREEN=sheet:batch`（全部）/ `sheet:all`（12 族代表）/
/// `sheet:<form>`（单族）。产物落在 `SHOT_DIR`，默认 `docs/identity`。
class IdentitySheets {
  IdentitySheets._();

  static const int width = 1280;
  static const int height = 720;
  static const int pad = 16;
  static const int gap = 8;
  static const int cellSmall = 48;
  static const int cellBig = 64;

  /// 12 族顺序固定，报告与截图按此排列。
  static const List<String> forms = <String>[
    'coccus',
    'blob',
    'bacillus',
    'spiral',
    'cluster',
    'fish',
    'tetrapod',
    'dino',
    'mammal',
    'primate',
    'building',
    'singularity',
  ];

  static List<_Entity> _entities(ContentBundle content) {
    final List<_Entity> out = <_Entity>[
      for (final Generator g in content.generators)
        _Entity(g.id, g.visual.form.name, g.visual),
      for (final Node n in content.nodes) _Entity(n.id, n.visual.form.name, n.visual),
    ];
    out.sort((_Entity a, _Entity b) => a.id.compareTo(b.id));
    return out;
  }

  /// 12 族代表：每族取 id 最小的生成器，没有生成器就取 id 最小的节点。
  static List<_Entity> _representatives(List<_Entity> all) {
    final List<_Entity> out = <_Entity>[];
    for (final String f in forms) {
      final List<_Entity> group =
          all.where((_Entity e) => e.form == f).toList(growable: false);
      if (group.isEmpty) continue;
      _Entity pick = group.first;
      for (final _Entity e in group) {
        if (e.id.startsWith('g.')) {
          pick = e;
          break;
        }
      }
      out.add(pick);
    }
    return out;
  }

  /// 渲染并落盘。返回写出的页数。
  static Future<int> render({
    required ContentBundle content,
    required Tokens tokens,
    required String dir,
    String only = '',
  }) async {
    final List<_Entity> all = _entities(content);
    Directory(dir).createSync(recursive: true);
    int written = 0;

    if (only.isEmpty || only == 'all' || only == 'batch') {
      await _renderOne(
        base: '$dir/all',
        label: 'all',
        kind: 'representative',
        rows: _representatives(all),
        tokens: tokens,
        cell: cellBig,
        cols: 6,
      );
      written++;
      // 12 族代表的大图（224px/格）：给人工复核「这个子核像不像它声称的东西」，
      // 48px 网格只够判可分性，看不清结构。
      await _renderOne(
        base: '$dir/all-zoom',
        label: 'all',
        kind: 'representative',
        rows: _representatives(all),
        tokens: tokens,
        cell: 224,
        cols: 4,
      );
      written++;
    }

    // `quiz` / `quiz:<form>` / `quiz:all`：A3 盲测题面。位置即编号，答案单独落盘。
    if (only == 'quiz:all') {
      int n = 0;
      for (final String f in forms) {
        final List<_Entity> rows = _quizArchetypes(all, f);
        if (rows.isEmpty) continue;
        await _renderOne(
          base: '$dir/quiz-$f',
          label: f,
          kind: 'quiz',
          rows: rows,
          tokens: tokens,
          cell: 180,
          cols: 3,
          drawNumbers: true,
        );
        n++;
      }
      return n;
    }
    if (only == 'quiz' || only.startsWith('quiz:')) {
      final String f = only.startsWith('quiz:') ? only.substring(5) : '';
      final (List<_Entity> rows, bool perFamily) = f.isEmpty
          ? (_quizFamilies(all), false)
          : (_quizArchetypes(all, f), true);
      if (rows.isEmpty) return 0;
      await _renderOne(
        base: '$dir/${f.isEmpty ? 'quiz-family' : 'quiz-$f'}',
        label: f.isEmpty ? 'quiz' : f,
        kind: 'quiz',
        rows: rows,
        tokens: tokens,
        cell: 180,
        cols: perFamily ? 3 : 4,
        drawNumbers: true,
      );
      return 1;
    }

    // `zoom:<form>`：单族全部实体，**自适应格大小**（尽量大），用于逐子核复核结构。
    // 48px 网格只够判可分性，224px 代表页又每族只有一个代表——两者之间正好缺这一档。
    if (only.startsWith('zoom:')) {
      final String f = only.substring('zoom:'.length);
      final List<_Entity> rows =
          all.where((_Entity e) => e.form == f).toList(growable: false);
      if (rows.isEmpty) return 0;
      final (int cols, int cell) = _fit(rows.length);
      await _renderOne(
        base: '$dir/zoom-$f',
        label: f,
        kind: 'zoom',
        rows: rows,
        tokens: tokens,
        cell: cell,
        cols: cols,
      );
      return 1;
    }

    for (final String f in forms) {
      if (only.isNotEmpty && only != f) continue;
      final List<_Entity> rows =
          all.where((_Entity e) => e.form == f).toList(growable: false);
      if (rows.isEmpty) continue;
      final int cols =
          math.max(1, (width - 2 * pad + gap) ~/ (cellSmall + gap));
      // 两版：full = kernel + 部件（A2 判族内可分用），
      //      -k = 只 kernel（A1/A1b 判族签名用，部件会改包围盒与孔洞数）
      for (final bool parts in <bool>[true, false]) {
        await _renderOne(
          base: parts ? '$dir/$f' : '$dir/$f-k',
          label: f,
          kind: 'form',
          rows: rows,
          tokens: tokens,
          cell: cellSmall,
          cols: cols,
          withParts: parts,
        );
        written++;
      }
    }
    return written;
  }

  /// 题面用的确定性随机（xorshift32，跨平台同序，不依赖 dart:math 的实现细节）。
  static int _rand(int state) {
    int x = state & 0xFFFFFFFF;
    x ^= (x << 13) & 0xFFFFFFFF;
    x ^= x >> 17;
    x ^= (x << 5) & 0xFFFFFFFF;
    return x & 0xFFFFFFFF;
  }

  static const int _quizSeed = 20261201;

  /// 族间题面：12 个族各抽 1 个实体，位置打乱。
  static List<_Entity> _quizFamilies(List<_Entity> all) {
    final List<_Entity> out = <_Entity>[];
    int st = _quizSeed;
    for (final String f in forms) {
      final List<_Entity> group =
          all.where((_Entity e) => e.form == f).toList(growable: false);
      if (group.isEmpty) continue;
      st = _rand(st);
      out.add(group[st % group.length]);
    }
    // 洗牌：Fisher-Yates，同样用确定性随机
    for (int i = out.length - 1; i > 0; i--) {
      st = _rand(st);
      final int j = st % (i + 1);
      final _Entity t = out[i];
      out[i] = out[j];
      out[j] = t;
    }
    return out;
  }

  /// 族内题面：该族抽 6 个**不同子核**的实体（archetype 级辨认可），位置打乱。
  static List<_Entity> _quizArchetypes(List<_Entity> all, String form) {
    final Map<String, List<_Entity>> byKernel = <String, List<_Entity>>{};
    for (final _Entity e in all) {
      if (e.form != form) continue;
      final String k = tupleFor(
        e.id,
        e.form,
        e.visual.ornament.name,
        seedFromId(e.id),
      ).kernel;
      (byKernel[k] ??= <_Entity>[]).add(e);
    }
    final List<String> keys = byKernel.keys.toList()..sort();
    int st = _quizSeed + form.hashCode;
    final List<_Entity> out = <_Entity>[];
    final List<String> picked = <String>[];
    while (picked.length < keys.length && out.length < 6) {
      st = _rand(st);
      final String k = keys[st % keys.length];
      if (picked.contains(k)) continue;
      picked.add(k);
      final List<_Entity> g = byKernel[k]!;
      st = _rand(st);
      out.add(g[st % g.length]);
    }
    for (int i = out.length - 1; i > 0; i--) {
      st = _rand(st);
      final int j = st % (i + 1);
      final _Entity t = out[i];
      out[i] = out[j];
      out[j] = t;
    }
    return out;
  }

  /// 选一组 (列数, 格边长) 让 n 个实体在画布内尽量大。
  ///
  /// 单族实体数从 11（spiral）到 128（cluster），固定格边长要么放不下、
  /// 要么把小族画得太小，所以按「最大化格边长」反解。
  static (int, int) _fit(int n) {
    int bestCols = 1;
    int bestCell = 0;
    for (int cols = 1; cols <= n; cols++) {
      final int rows = (n + cols - 1) ~/ cols;
      final int byW = (width - 2 * pad - gap * (cols - 1)) ~/ cols;
      final int byH = (height - 2 * pad - gap * (rows - 1)) ~/ rows;
      final int cell = math.min(byW, byH).clamp(8, 224);
      if (cell > bestCell) {
        bestCell = cell;
        bestCols = cols;
      }
    }
    return (bestCols, bestCell);
  }

  static Future<void> _renderOne({
    required String base,
    required String label,
    required String kind,
    required List<_Entity> rows,
    required Tokens tokens,
    required int cell,
    required int cols,
    bool withParts = true,
    bool drawNumbers = false,
  }) async {
    final int n = rows.length;
    final int gridRows = (n + cols - 1) ~/ cols;
    // 题面要在格子下方写编号，格距放大到 26
    final double g = drawNumbers ? 26.0 : gap.toDouble();
    final double usedW = (cols * cell + (cols - 1) * g).toDouble();
    final double usedH = (gridRows * cell + (gridRows - 1) * g + (drawNumbers ? 16 : 0)).toDouble();
    final double ox = math.max(0.0, (width - usedW) / 2);
    final double oy = math.max(0.0, (height - usedH) / 2);

    final ui.PictureRecorder rec = ui.PictureRecorder();
    final Canvas canvas = Canvas(
      rec,
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      Paint()..color = tokens.bg,
    );

    final List<Map<String, Object>> cells = <Map<String, Object>>[];
    for (int i = 0; i < n; i++) {
      final int r = i ~/ cols;
      final int c = i % cols;
      final double x = ox + c * (cell + g);
      final double y = oy + r * (cell + g);
      PortraitPainter.paintSilhouette(
        canvas,
        Rect.fromLTWH(x, y, cell.toDouble(), cell.toDouble()).deflate(2),
        rows[i].visual,
        id: rows[i].id,
        withParts: withParts,
      );
      // tuple 一律走 S 层绑定表（与真实渲染同一条路径），不在这里另算一遍
      final SlotTuple tup = tupleFor(
        rows[i].id,
        rows[i].form,
        rows[i].visual.ornament.name,
        seedFromId(rows[i].id),
      );
      if (drawNumbers) {
        final TextPainter tp = TextPainter(
          text: TextSpan(
            text: '${i + 1}',
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x + cell / 2 - tp.width / 2, y + cell + 4));
      }
      cells.add(<String, Object>{
        'slot': i,
        'id': rows[i].id,
        'form': rows[i].form,
        'kernel': tup.kernel,
        // 部件也进清单：A2 要按 (kernel, parts) 这个 tuple 分组——
        // 同 tuple 的两个 id 按 §3.4 本来就允许长得一样，不能被算成"不可分"。
        'parts': tup.parts,
        'x': x.toDouble(),
        'y': y.toDouble(),
        'cell': cell,
      });
    }

    final ui.Picture pic = rec.endRecording();
    final ui.Image image = await pic.toImage(width, height);
    pic.dispose();
    final ByteData? png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (png == null) {
      throw StateError('toByteData 返回 null：$label');
    }
    File('$base.png').writeAsBytesSync(png.buffer.asUint8List());

    final Map<String, Object> manifest = <String, Object>{
      'png': '$base.png',
      'label': label,
      'kind': kind,
      'variant': withParts ? 'full' : 'kernel',
      'algo': 'silhouette-v1',
      'width': width,
      'height': height,
      'pad': pad,
      'gap': gap,
      'cell': cell,
      'cols': cols,
      'rows': gridRows,
      'count': n,
      'cells': cells,
    };
    const JsonEncoder encoder = JsonEncoder.withIndent(' ');
    File('$base.json').writeAsStringSync(encoder.convert(manifest));

    // A3 盲测答案表：题面只有 slot 序号，答案单独一份，避免看图的人顺手读到。
    File('$base-answers.json').writeAsStringSync(
      jsonEncode(<String, Object>{
        'label': label,
        'answers': <String, String>{
          for (final Map<String, Object> c in cells)
            '${c['slot']}': '${c['id']}',
        },
      }),
    );
    stdout.writeln('SHEET_SAVED $base.png cells=$n grid=${cols}x$gridRows');
  }
}

class _Entity {
  const _Entity(this.id, this.form, this.visual);
  final String id;
  final String form;
  final PortraitVisual visual;
}
