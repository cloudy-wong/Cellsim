/// S9 观测日志：按页阅读，页序随时代解锁。
///
/// 体例是「冷记录 + 未解问题」，所以排版按档案处理：等宽数字、行距宽、无装饰卡片。
library;

import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../data/logs.dart';
import '../l10n/l10n.dart';
import '../theme/tokens.dart';

class LogsScreen extends StatefulWidget {
  const LogsScreen({
    super.key,
    required this.tokens,
    required this.engine,
    required this.book,
    required this.eras,
  });

  final Tokens tokens;
  final GameEngine engine;
  final LogBook book;
  final List<Era> eras;

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends State<LogsScreen> {
  int _page = 1;

  Tokens get t => widget.tokens;

  @override
  Widget build(BuildContext context) {
    final Map<int, List<LogEntry>> pages = widget.book.byPage;
    final int total = widget.book.pageCount;
    final int currentEra = widget.engine.save.eraIndex;

    if (pages.isEmpty) {
      return Scaffold(
        backgroundColor: t.bg,
        body: Center(
          child: Text(tr('暂无观测记录'), style: t.styles['body']!.copyWith(color: t.textDisabled)),
        ),
      );
    }

    _page = _page.clamp(1, total);
    final List<LogEntry> entries = pages[_page] ?? const <LogEntry>[];
    final int pageEra = widget.book.eraOfPage(_page);
    final bool unlocked = currentEra >= pageEra;
    String eraName = '';
    for (final Era e in widget.eras) {
      if (e.index == pageEra) {
        eraName = e.name;
        break;
      }
    }

    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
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
                  Text(tr('观测日志'),
                      style: t.styles['title']!.copyWith(color: t.textPrimary)),
                  const SizedBox(width: 12),
                  Text('${tr('第')} $_page / $total${tr(' 页')}',
                      style: t.numeric(t.styles['label']!)
                          .copyWith(color: t.textSecondary)),
                  const Spacer(),
                  if (entries.isNotEmpty)
                    Text(
                      entries.first.title,
                      style: t.styles['label']!.copyWith(
                        color: t.accentOf(pageEra).withValues(alpha: 0.9),
                      ),
                    ),
                ],
              ),
            ),
            // 页签：未解锁的页显示为锁态，点不开
            Container(
              height: 44,
              decoration: BoxDecoration(
                color: t.surfaceAlt.withValues(alpha: 0.5),
                border: Border(bottom: BorderSide(color: t.line)),
              ),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                itemCount: total,
                itemBuilder: (BuildContext context, int i) {
                  final int p = i + 1;
                  final bool ok = currentEra >= widget.book.eraOfPage(p);
                  final bool active = p == _page;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: InkWell(
                      onTap: ok ? () => setState(() => _page = p) : null,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: active
                              ? t.accentOf(widget.book.eraOfPage(p))
                                  .withValues(alpha: 0.20)
                              : Colors.transparent,
                          border: Border.all(
                            color: active
                                ? t.accentOf(widget.book.eraOfPage(p))
                                : t.line,
                          ),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          ok ? p.toString().padLeft(2, '0') : '··',
                          style: t.numeric(t.styles['label']!).copyWith(
                            color: ok
                                ? (active ? t.textPrimary : t.textSecondary)
                                : t.textDisabled,
                            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Expanded(
              child: !unlocked
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          '${tr('本页记录需要抵达第 ')}$pageEra${tr(' 时代（')}$eraName${tr('）后才能读出。')}',
                          textAlign: TextAlign.center,
                          style: t.styles['body']!
                              .copyWith(color: t.textDisabled, height: 1.6),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 40),
                      itemCount: entries.length,
                      itemBuilder: (BuildContext context, int i) =>
                          _entry(entries[i], pageEra),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(LogEntry e, int pageEra) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 22,
            child: Text(e.order.toString(),
                style: t.numeric(t.styles['label']!)
                    .copyWith(color: t.accentOf(pageEra).withValues(alpha: 0.8))),
          ),
          Expanded(
            child: Text(
              e.text,
              style: t.numeric(t.styles['body']!).copyWith(
                    color: t.textPrimary,
                    height: 1.75,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
