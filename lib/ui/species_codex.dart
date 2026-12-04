// 文件路径: lib/ui/species_codex.dart
// 用途: v1.13.7 新增「物种档案」界面 —— 点培养皿里的物种/细胞结构，看详细介绍。
//
// 用户 2026-12-03：「增加一个界面：在主界面点击当前物种或者细胞结构时候，
// 可以看到详细的介绍」。所以这一页是**只读的介绍页**，不承担操作：
//   · 左边大图（会呼吸/漂移的同一套肖像，放大看剪影与器官）
//   · 右上数值：单价、每个产出、当前拥有、占总量比例
//   · 中部长描述（content 里的 desc）+ 解锁条件（requires 链）
//   · 下部内部结构：用 CompositionCatalog 的层级，逐层列出「名称 · 层级 · 说明」
//     （这正是 v1.13.4 去掉的那个环形交互界面的**文字版**，不再画环、不占视口）
//
// 不写存档、不碰引擎状态：所有数字都从传入的快照读，关掉页面不影响任何进度。

library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

import '../data/composition.dart';
import '../l10n/l10n.dart';
import '../painting/cell_portrait.dart';
import '../theme/tokens.dart';

class SpeciesCodexScreen extends StatelessWidget {
  const SpeciesCodexScreen({
    super.key,
    required this.content,
    required this.tokens,
    required this.generator,
    required this.owned,
    required this.balance,
    required this.totalRate,
    this.time = 0,
  });

  final ContentBundle content;
  final Tokens tokens;
  final Generator generator;

  /// 当前拥有数量（快照）。
  final int owned;

  /// 该物种所属线的余额（快照），用来算「还能买几个」。
  final double balance;

  /// 该线总产出速率（快照），用来算这个物种的占比。
  final double totalRate;

  /// 动画时间（秒），由调用方按帧传入；传 0 就是静态。
  final double time;

  Color get _accent =>
      generator.line == ContentLine.symbol ? tokens.symbol : tokens.protoplasm;

  @override
  Widget build(BuildContext context) {
    final Tokens t = tokens;
    final bool wide = MediaQuery.sizeOf(context).width >= 900;
    final double unitPrice = generator.unitCost(owned);

    final Widget portrait = _portrait(t);
    final Widget facts = _facts(t, unitPrice);
    final Widget text = _text(t);

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _header(context, t),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 980),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              SizedBox(width: 320, child: portrait),
                              const SizedBox(width: 24),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    facts,
                                    const SizedBox(height: 18),
                                    text,
                                  ],
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Center(child: portrait),
                              const SizedBox(height: 14),
                              facts,
                              const SizedBox(height: 16),
                              text,
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context, Tokens t) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back, size: 20, color: t.textSecondary),
            tooltip: tr('返回培养皿'),
          ),
          Text(
            tr('物种档案'),
            style: t.styles['title']!.copyWith(color: t.textPrimary),
          ),
          const SizedBox(width: 12),
          Text(
            '${tr('第 ')}${generator.era}${tr(' 时代')} · '
            '${generator.line == ContentLine.symbol ? tr('符号线') : tr('生物线')}',
            style: t.styles['label']!.copyWith(color: t.textSecondary),
          ),
          const Spacer(),
          Text(
            tr('点空白处收割 · 本页只读'),
            style: t.styles['label']!.copyWith(color: t.textDisabled),
          ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  Widget _portrait(Tokens t) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: _accent.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            // 静态底盘：一圈淡淡的目标环，让剪影不显得孤零零漂在空白里。
            CustomPaint(
              painter: _CodexRingPainter(accent: _accent),
              child: const SizedBox.expand(),
            ),
            CellPortrait(
              id: generator.id,
              visual: generator.visual,
              size: 220,
              time: time,
              highlight: owned > 0,
            ),
          ],
        ),
      ),
    );
  }

  Widget _facts(Tokens t, double unitPrice) {
    final int affordable = _affordable(unitPrice);
    final double share = totalRate <= 0 ? 0 : generator.baseOutput * owned;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border.all(color: t.line),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                generator.name,
                style: t.styles['title']!.copyWith(
                  color: t.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  '×$owned',
                  style: t.numeric(t.styles['label']!).copyWith(
                    color: owned > 0 ? _accent : t.textDisabled,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 10,
            children: <Widget>[
              _kv(t, tr('单价'), formatNumber(unitPrice), _accent),
              _kv(t, tr('每个产出'), '${formatNumber(generator.baseOutput)}/s', _accent),
              _kv(
                t,
                tr('当前总产出'),
                '${formatNumber(share)}/s',
                share > 0 ? _accent : t.textDisabled,
              ),
              _kv(
                t,
                tr('余额可买'),
                affordable > 0 ? '$affordable${tr(' 个')}' : tr('不足 1 个'),
                affordable > 0 ? t.symbol : t.textDisabled,
              ),
            ],
          ),
        ],
      ),
    );
  }

  int _affordable(double unitPrice) {
    if (unitPrice <= 0) return 0;
    // 等比涨价：n 个的总价 = baseCost·g^n·(g^n-1)/(g-1)，这里只要粗略上界，
    // 用逐次累加 12 步即可（展示用，不参与任何数值判定）。
    double left = balance;
    int n = 0;
    for (int i = 0; i < 12; i++) {
      final double price = generator.unitCost(owned + i);
      if (left + 1e-9 < price) break;
      left -= price;
      n++;
    }
    return n;
  }

  Widget _kv(Tokens t, String key, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          key,
          style: t.styles['label']!.copyWith(color: t.textDisabled),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: t.numeric(t.styles['label']!).copyWith(
            color: color,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _text(Tokens t) {
    final List<Generator> requires = <Generator>[
      for (final String id in generator.requires)
        if (content.generator(id) != null) content.generator(id)!,
    ];
    final CompositionPart root = CompositionCatalog.rootFor(generator.visual);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionTitle(t, tr('说明')),
        const SizedBox(height: 6),
        Text(
          generator.desc.isEmpty
              ? tr('这个物种还没有自己的记述。')
              : generator.desc,
          style: t.styles['body']!.copyWith(
            color: t.textSecondary,
            height: 1.7,
          ),
        ),
        const SizedBox(height: 20),
        _sectionTitle(t, tr('在培养皿里的位置')),
        const SizedBox(height: 6),
        Text(
          _placementText(requires),
          style: t.styles['body']!.copyWith(
            color: t.textSecondary,
            height: 1.7,
          ),
        ),
        const SizedBox(height: 20),
        _sectionTitle(t, tr('内部结构')),
        const SizedBox(height: 8),
        _structure(t, root, 0),
      ],
    );
  }

  String _placementText(List<Generator> requires) {
    if (requires.isEmpty) {
      return '${tr('本时代达到第')} ${generator.era}${tr(' 时代即可购买，没有前置物种。')}'
          '${owned > 0 ? '${tr('你现在养了')} $owned${tr(' 个。')}' : tr('它还没有出现在你的培养皿里。')}';
    }
    final String names = requires.map((Generator g) => g.name).join('、');
    return '${tr('需要先拥有')} $names${tr(' 至少 1 个，采购清单里才会出现它。')}'
        '${owned > 0 ? '${tr('你已经养了')} $owned${tr(' 个。')}' : ''}';
  }

  Widget _sectionTitle(Tokens t, String text) {
    return Row(
      children: <Widget>[
        Container(width: 3, height: 13, color: _accent.withValues(alpha: 0.8)),
        const SizedBox(width: 7),
        Text(
          text,
          style: t.styles['label']!.copyWith(
            color: t.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  /// 内部结构：第一层展开成卡片，第二层缩进列出。用文字代替图形 ——
  /// v1.13.4 去掉环形交互界面后，这套层级数据正好在这里复用。
  Widget _structure(Tokens t, CompositionPart root, int depth) {
    final List<CompositionPart> children = root.children;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: t.surfaceAlt,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: t.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${root.name} · ${root.tier.label}',
                style: t.styles['label']!.copyWith(
                  color: _accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (root.desc.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  root.desc,
                  style: t.styles['label']!.copyWith(color: t.textSecondary),
                ),
              ],
            ],
          ),
        ),
        for (final CompositionPart p in children)
          Padding(
            padding: EdgeInsets.fromLTRB(14, 8 + depth * 6, 0, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 8),
                  child: Container(
                    width: 5,
                    height: 5,
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: 0.8),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '${p.name}（${p.tier.label}）',
                        style: t.styles['label']!.copyWith(
                          color: t.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (p.desc.isNotEmpty)
                        Text(
                          p.desc,
                          style: t.styles['label']!.copyWith(
                            color: t.textSecondary,
                            height: 1.5,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 大图背后的目标环：两圈细线 + 四个刻度，纯装饰。
class _CodexRingPainter extends CustomPainter {
  const _CodexRingPainter({required this.accent});

  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset c = size.center(Offset.zero);
    final double r = math.min(size.width, size.height) * 0.42;
    final Paint ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = accent.withValues(alpha: 0.22);
    canvas.drawCircle(c, r, ring);
    canvas.drawCircle(
      c,
      r * 0.72,
      ring..color = accent.withValues(alpha: 0.12),
    );
    final Paint tick = Paint()
      ..strokeWidth = 1.4
      ..color = accent.withValues(alpha: 0.35);
    for (int i = 0; i < 4; i++) {
      final double a = i * math.pi / 2;
      final Offset from = c + Offset(math.cos(a), math.sin(a)) * (r * 0.92);
      final Offset to = c + Offset(math.cos(a), math.sin(a)) * r;
      canvas.drawLine(from, to, tick);
    }
  }

  @override
  bool shouldRepaint(_CodexRingPainter old) => old.accent != accent;
}
