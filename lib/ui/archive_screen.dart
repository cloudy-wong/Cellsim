/// S11 未观测档案：承载「进化谱系里被隐藏的锁定节点」。
///
/// 为什么单独一页：v1.1 把 S2 改成单链伪 3D 后，未观测节点**完全不绘制**
/// （玩家明确要求），于是需要另一个地方回答"前面还有什么"。
///
/// 表达上的取舍：
///   - **只给剪影，不给配色**：用 `BlendMode.srcIn` 把肖像压成单色剪影，
///     保留"形状线索"（是圆的还是带鞭毛的）但不剧透它属于哪个时代色系；
///   - **名字照给**：这是目标，不是剧透 —— 不给名字就变成"纯未知"，玩家没法规划；
///   - **前置写清楚**：`需先观测 A、B`，让"下一步该点哪里"有落点；
///   - 缺口金额只在**本时代已开启**时显示，未来时代的节点只显示"第 N 时代"。
library;

import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../l10n/l10n.dart';
import '../painting/cell_portrait.dart';
import '../theme/tokens.dart';

class ArchiveScreen extends StatefulWidget {
  const ArchiveScreen({
    super.key,
    required this.content,
    required this.tokens,
    required this.engine,
    this.perfDrive = false,
  });

  final ContentBundle content;
  final Tokens tokens;
  final GameEngine engine;

  /// 预留：与其它屏一致的帧时间采集开关（本页是 ListView，暂不参与采集）。
  final bool perfDrive;

  @override
  State<ArchiveScreen> createState() => _ArchiveScreenState();
}

class _ArchiveScreenState extends State<ArchiveScreen> {
  Tokens get t => widget.tokens;
  ContentBundle get content => widget.content;
  GameEngine get engine => widget.engine;

  /// 未观测的节点，按 (时代, 原序) 排。
  List<Node> get _locked {
    final Set<String> seen = engine.save.unlockedNodeIds;
    final List<Node> out = <Node>[
      for (final Node n in content.nodes)
        if (!seen.contains(n.id)) n,
    ];
    out.sort((Node a, Node b) {
      final int e = a.era.compareTo(b.era);
      if (e != 0) return e;
      return content.nodes.indexOf(a).compareTo(content.nodes.indexOf(b));
    });
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final List<Node> locked = _locked;
    final int total = content.nodes.length;
    final int seen = total - locked.length;

    // 一次算好分组，避免 build 里反复遍历
    final Map<int, List<Node>> byEra = <int, List<Node>>{};
    for (final Node n in locked) {
      byEra.putIfAbsent(n.era, () => <Node>[]).add(n);
    }
    final List<int> eras = byEra.keys.toList()..sort();

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            _topBar(context, seen, total),
            Expanded(
              child: locked.isEmpty
                  ? _emptyState()
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      // 每个时代 1 个分组头 + N 行
                      itemCount: _itemCount(byEra, eras),
                      itemBuilder: (BuildContext context, int index) =>
                          _itemAt(context, byEra, eras, index),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context, int seen, int total) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(bottom: BorderSide(color: t.line)),
      ),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: Icon(Icons.arrow_back, size: 20, color: t.textSecondary),
          ),
          Text(tr('未观测档案'), style: t.styles['title']!.copyWith(color: t.textPrimary)),
          const SizedBox(width: 12),
          Text(
            '${tr('已观测')} $seen / $total',
            style: t.numeric(t.styles['label']!).copyWith(color: t.textSecondary),
          ),
          const Spacer(),
          // 窄屏放不下这句提示，直接隐藏（U2 不许挤压换行）
          if (MediaQuery.sizeOf(context).width >= 620)
            Text(tr('只有形状与前置，观测后才会显色'),
                style: t.styles['label']!.copyWith(color: t.textDisabled)),
        ],
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Text(
        tr('全部内容都已观测 —— 这个档案页可以空着了'),
        style: t.styles['body']!.copyWith(color: t.textDisabled),
      ),
    );
  }

  int _itemCount(Map<int, List<Node>> byEra, List<int> eras) {
    int n = 0;
    for (final int e in eras) {
      n += 1 + byEra[e]!.length;
    }
    return n;
  }

  /// ListView 是一维的：把"分组头 + 行"摊平，靠游标还原。
  Widget _itemAt(
    BuildContext context,
    Map<int, List<Node>> byEra,
    List<int> eras,
    int index,
  ) {
    int cursor = 0;
    for (final int e in eras) {
      final List<Node> list = byEra[e]!;
      if (index == cursor) return _eraHeader(e, list.length);
      cursor++;
      if (index < cursor + list.length) {
        return _row(context, list[index - cursor]);
      }
      cursor += list.length;
    }
    return const SizedBox.shrink();
  }

  Widget _eraHeader(int era, int lockedCount) {
    final Era? e = content.eraByIndex[era];
    final bool open = era <= engine.save.eraIndex;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: <Widget>[
          Container(
            width: 3,
            height: 14,
            color: t.accentOf(era),
            margin: const EdgeInsets.only(right: 8),
          ),
          Text(
            '${tr('第 ')}$era${tr(' 时代')} · ${e?.name ?? ''}',
            style: t.styles['label']!.copyWith(
                  color: t.accentOf(era),
                  fontWeight: FontWeight.w600,
                ),
          ),
          const SizedBox(width: 8),
          Text(
            open ? '${tr('未观测')} $lockedCount' : tr('未开启'),
            style: t.numeric(t.styles['label']!).copyWith(
                  color: open ? t.textSecondary : t.textDisabled,
                ),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, Node n) {
    final bool eraOpen = n.era <= engine.save.eraIndex;
    final bool ready = engine.canUnlockNode(n);
    final double balance = engine.balanceOf(n.line);
    final double gap = (n.cost - balance).clamp(0, double.infinity);

    String status;
    if (!eraOpen) {
      status = '${tr('第 ')}${n.era}${tr(' 时代')}';
    } else if (!ready) {
      status = tr('前置未达成');
    } else if (gap <= 0) {
      status = tr('可观测');
    } else {
      status = '${tr('差')} ${formatNumber(gap)}';
    }

    return InkWell(
      onTap: () => _showDetail(context, n),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: t.line.withValues(alpha: 0.5))),
        ),
        child: Row(
          children: <Widget>[
            // 剪影：srcIn 把整块图形压成单色，只留形状
            Opacity(
              opacity: eraOpen ? 0.85 : 0.45,
              child: ColorFiltered(
                colorFilter: ColorFilter.mode(
                  eraOpen ? t.textDisabled : t.line,
                  BlendMode.srcIn,
                ),
                child: CellPortrait(
                  id: n.id,
                  visual: n.visual,
                  size: 34,
                  time: 0,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        n.name,
                        style: t.styles['body']!.copyWith(
                              color: eraOpen ? t.textPrimary : t.textDisabled,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      const SizedBox(width: 6),
                      if (n.line == ContentLine.symbol)
                        Text('σ',
                            style: t.styles['label']!
                                .copyWith(color: t.symbol)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _requiresLabel(n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.styles['label']!.copyWith(color: t.textDisabled),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              status,
              style: t.numeric(t.styles['label']!).copyWith(
                    color: status == tr('可观测') ? t.positive : t.textSecondary,
                  ),
            ),
            // 买得起就直接在这里点，不必再进弹窗 —— 玩家反馈"这里也没解锁按钮"
            if (eraOpen && ready && gap <= 0) ...<Widget>[
              const SizedBox(width: 10),
              SizedBox(
                height: 30,
                child: TextButton(
                  onPressed: () => _unlock(n),
                  style: TextButton.styleFrom(
                    backgroundColor: t.protoplasm.withValues(alpha: 0.16),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  child: Text(
                    tr('解锁'),
                    style: t.styles['label']!.copyWith(
                          color: t.protoplasm,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 解锁并刷新：解锁后该节点离开"未观测"列表，行消失本身就是反馈。
  void _unlock(Node n) {
    final String name = n.name;
    engine.unlockNode(n);
    setState(() {});
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text('${tr('已观测')}：$name', style: t.styles['body']!),
        duration: const Duration(milliseconds: 1600),
        behavior: SnackBarBehavior.floating,
        backgroundColor: t.surfaceAlt,
      ),
    );
  }

  String _requiresLabel(Node n) {
    if (n.requires.isEmpty) return tr('无前置');
    final List<String> names = <String>[
      for (final String id in n.requires) content.node(id)?.name ?? id,
    ];
    return '${tr('需先观测')}：${names.join(' · ')}';
  }

  void _showDetail(BuildContext context, Node n) {
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: t.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  ColorFiltered(
                    colorFilter: ColorFilter.mode(t.textDisabled, BlendMode.srcIn),
                    child: CellPortrait(
                        id: n.id, visual: n.visual, size: 40, time: 0),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(n.name,
                        style: t.styles['title']!.copyWith(color: t.textPrimary)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                n.era <= engine.save.eraIndex ? n.desc : tr('尚未观测到这一时代。'),
                style: t.styles['body']!.copyWith(color: t.textSecondary),
              ),
              const SizedBox(height: 10),
              Text(_requiresLabel(n),
                  style: t.styles['label']!.copyWith(color: t.textDisabled)),
              const SizedBox(height: 6),
              Text(
                '${tr('成本')} ${formatNumber(n.cost)} ${n.line == ContentLine.symbol ? 'σ' : 'φ'}',
                style: t.numeric(t.styles['label']!)
                    .copyWith(color: t.textSecondary),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  // 弹窗里也要能直接解锁（玩家反馈：这里只有一个"知道了"）
                  if (n.era <= engine.save.eraIndex &&
                      engine.canUnlockNode(n) &&
                      engine.balanceOf(n.line) >= n.cost) ...<Widget>[
                    SizedBox(
                      height: 34,
                      child: TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _unlock(n);
                        },
                        style: TextButton.styleFrom(
                          backgroundColor: t.protoplasm.withValues(alpha: 0.18),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        child: Text(
                          '${tr('解锁')} · ${formatNumber(n.cost)}'
                          '${n.line == ContentLine.symbol ? 'σ' : 'φ'}',
                          style: t.styles['label']!.copyWith(
                                color: t.protoplasm,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  SizedBox(
                    height: 34,
                    child: TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: Text(
                        tr('知道了'),
                        style: t.styles['label']!
                            .copyWith(color: t.textSecondary),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
