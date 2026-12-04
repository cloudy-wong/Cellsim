/// S4 成就页：按时代分组的网格，96dp 肖像 + 名称 + 条件进度条。
///
/// 只读：达成与否由 `GameEngine.checkAchievements()` 在 tick 里每秒判定一次，
/// 本页不做判定，避免「打开页面就解锁」的副作用。
///
/// 布局按 §5 三断点：compact 1 列 / medium 2 列 / expanded 3 列。
/// 用 SliverGrid 懒加载（P2），150 条不会一次性建完。
library;

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../l10n/l10n.dart';
import '../painting/cell_portrait.dart';
import '../theme/tokens.dart';

/// 肖像尺寸：§6 S4 规定 96dp。
const double _portraitSize = 96;

/// 卡片固定高度，由内容反算：肖像 96 + 上下 padding 12×2。
/// 用 mainAxisExtent 而非 childAspectRatio，避免不同列宽下高度漂移导致溢出。
const double _cardExtent = 120;

class AchievementsScreen extends StatelessWidget {
  const AchievementsScreen({
    super.key,
    required this.content,
    required this.tokens,
    required this.engine,
  });

  final ContentBundle content;
  final Tokens tokens;
  final GameEngine engine;

  @override
  Widget build(BuildContext context) {
    final Tokens t = tokens;
    final int total = content.achievements.length;
    final int done = engine.save.achievementIds.length;

    final List<_Section> sections = _sections();

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _header(context, t, done, total),
            Expanded(
              // 用一层时间驱动器包住滚动区：只有这里每帧重建，
              // 页头与分组头不动。减弱动效时 driver 仍跑，但 time 传 0。
              child: _AchievementClock(
                builder: (BuildContext context, double time) => LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    final int cols = c.maxWidth >= 900
                        ? 3
                        : (c.maxWidth >= 600 ? 2 : 1);
                    return CustomScrollView(
                      slivers: <Widget>[
                        for (final _Section s in sections) ...<Widget>[
                          SliverToBoxAdapter(child: _eraHeader(t, s)),
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: cols,
                                    mainAxisExtent: _cardExtent,
                                    mainAxisSpacing: 8,
                                    crossAxisSpacing: 8,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (BuildContext context, int i) =>
                                    _card(t, s.items[i], time),
                                childCount: s.items.length,
                              ),
                            ),
                          ),
                        ],
                        const SliverToBoxAdapter(child: SizedBox(height: 24)),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ 头部

  Widget _header(BuildContext context, Tokens t, int done, int total) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back, size: 20, color: t.textSecondary),
            tooltip: tr('返回（Esc）'),
          ),
          Text(tr('观测成就'), style: t.styles['title']!.copyWith(color: t.textPrimary)),
          const SizedBox(width: 12),
          Text(
            '$done / $total',
            style: t.numeric(t.styles['title']!).copyWith(color: t.protoplasm),
          ),
          const SizedBox(width: 12),
          Expanded(
            // 窄屏时总进度条只剩一条几像素的短线，看着像残影；直接不画，
            // 信息由「每时代 x/y」与每张卡的进度条承担。
            child: MediaQuery.sizeOf(context).width < 520
                ? const SizedBox.shrink()
                : _bar(
                    ratio: total == 0 ? 0 : done / total,
                    color: t.protoplasm,
                    height: 4,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _eraHeader(Tokens t, _Section s) {
    final Era? era = content.eraByIndex[s.era];
    final Color accent = t.accentOf(s.era);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Row(
        children: <Widget>[
          Container(width: 3, height: 16, color: accent),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${tr('第 ')}${s.era}${tr(' 时代 · ')}${era?.name ?? ''}',
              overflow: TextOverflow.ellipsis,
              style: t.styles['title']!.copyWith(color: accent),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${s.done} / ${s.items.length}',
            style: t.numeric(t.styles['label']!).copyWith(
              color: t.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ 卡片

  Widget _card(Tokens t, Achievement a, double time) {
    final bool done = engine.save.achievementIds.contains(a.id);
    final Color accent = t.accentOf(a.era);
    final ConditionProgress? p = conditionProgress(a.condition, engine);
    // 减弱动效下不呼吸（U9 的口径同样适用于本页）
    final double shown = engine.save.reducedMotion ? 0 : time;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: done ? t.surface : t.surface.withValues(alpha: 0.45),
        border: Border.all(
          color: done ? accent.withValues(alpha: 0.55) : t.line,
        ),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Opacity(
            opacity: done ? 1 : 0.3,
            child: CellPortrait(
              id: a.id,
              visual: a.visual,
              size: _portraitSize,
              // v1.1：接上时间片让肖像呼吸。录制结果有 LRU 缓存，
              // 每帧只是把缓存图按 0.98–1.02 缩放，150 条也不会掉帧。
              time: shown,
              lod: PortraitLod.medium,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.styles['label']!.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: done ? t.textPrimary : t.textSecondary,
                  ),
                ),
                Flexible(
                  child: Text(
                    // 未达成时给可读的条件原文（id 换成名字），比「未达成」有用
                    done
                        ? (a.desc.isEmpty
                              ? describeCondition(a.condition, engine)
                              : a.desc)
                        : describeCondition(a.condition, engine),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.numeric(t.styles['label']!).copyWith(
                      color: done ? t.textSecondary : t.textDisabled,
                      height: 1.35,
                    ),
                  ),
                ),
                _progressRow(t, p, done, accent),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 进度条 + 右侧读数。布尔型只给「已/未」，不画无意义的 0%。
  Widget _progressRow(
    Tokens t,
    ConditionProgress? p,
    bool done,
    Color accent,
  ) {
    final String label;
    final double ratio;
    if (done) {
      ratio = 1;
      label = tr('已达成');
    } else if (p == null) {
      ratio = 0;
      label = '—';
    } else if (p.binary) {
      ratio = p.ratio;
      label = tr('未解锁');
    } else {
      ratio = p.ratio;
      label = '${formatNumber(p.current)} / ${formatNumber(p.target)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _bar(
          ratio: ratio,
          color: done ? accent : accent.withValues(alpha: 0.45),
          height: 3,
        ),
        const SizedBox(height: 3),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: t
              .numeric(t.styles['label']!)
              .copyWith(
                fontSize: 11,
                color: done ? accent : t.textDisabled,
              ),
        ),
      ],
    );
  }

  Widget _bar({
    required double ratio,
    required Color color,
    required double height,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(2),
      child: Stack(
        children: <Widget>[
          Container(height: height, color: tokens.surfaceAlt),
          FractionallySizedBox(
            widthFactor: ratio.clamp(0.0, 1.0),
            child: Container(height: height, color: color),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ 分组

  List<_Section> _sections() {
    final Map<int, List<Achievement>> byEra = <int, List<Achievement>>{};
    for (final Achievement a in content.achievements) {
      final int era = a.era <= 0 ? 1 : a.era;
      (byEra[era] ??= <Achievement>[]).add(a);
    }
    final List<int> keys = byEra.keys.toList()..sort();
    return <_Section>[
      for (final int era in keys)
        _Section(
          era: era,
          items: byEra[era]!,
          done: byEra[era]!
              .where((Achievement a) => engine.save.achievementIds.contains(a.id))
              .length,
        ),
    ];
  }
}

class _Section {
  const _Section({
    required this.era,
    required this.items,
    required this.done,
  });

  final int era;
  final List<Achievement> items;
  final int done;
}

/// 成就页的呼吸时钟。
///
/// 为什么单独抽一个：本页是 [StatelessWidget]，而"每帧推进 time"只需要
/// 影响卡片区（页头、分组头不该跟着重建）。把 Ticker 收在这一层，
/// 重建范围就只有它建出来的那棵子树。
class _AchievementClock extends StatefulWidget {
  const _AchievementClock({required this.builder});

  final Widget Function(BuildContext context, double time) builder;

  @override
  State<_AchievementClock> createState() => _AchievementClockState();
}

class _AchievementClockState extends State<_AchievementClock>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _time = 0;

  @override
  void initState() {
    super.initState();
    _ticker = Ticker((Duration elapsed) {
      if (!mounted) return;
      setState(() => _time = elapsed.inMicroseconds / 1e6);
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _time);
}
