/// U8 取证页：120 张带渐变肖像卡连续滚动 10 秒，记录帧时间。
///
/// 目的：证明 P1（静态层录成 Picture + LRU ≤200）与 P2（ListView.builder 虚拟化）
/// 真的生效 —— 若把 120 张卡写成 Column，这一页会立刻掉帧。
///
/// 只由 `--dart-define=PERF_SCROLL=1` 触发，正式运行不进入。
/// 用法：[windows] flutter run -d windows --profile --dart-define=PERF_SCROLL=1
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart' hide Curves;
import 'package:sim_core/sim_core.dart';

import '../painting/cell_portrait.dart';
import '../theme/tokens.dart';

/// 卡片张数（U8 规定 120）。
const int kPerfCards = 120;

/// 采集窗口（秒）。规程写的是「连续滚动 10 秒」。
const int kPerfSeconds = 10;

/// 预热帧：首帧要建缓存、录 Picture，计入统计会污染均值。
const int kPerfWarmupFrames = 90;

/// 结果落盘路径。profile 模式下应用 stdout 不回传到 `flutter run` 终端，
/// 所以结果必须写文件（stdout 仍然写一份，debug 下可直接看到）。
const String _perfOut = String.fromEnvironment('PERF_OUT');

/// 滚动速度（逻辑像素/秒）。太快会让整屏每帧全换，太快太慢都不像真实滚动。
const double kPerfVelocity = 1400;

class PerfScrollScreen extends StatefulWidget {
  const PerfScrollScreen({
    super.key,
    required this.content,
    required this.tokens,
  });

  final ContentBundle content;
  final Tokens tokens;

  @override
  State<PerfScrollScreen> createState() => _PerfScrollScreenState();
}

class _PerfScrollScreenState extends State<PerfScrollScreen> {
  final ScrollController _controller = ScrollController();
  final List<double> _frameMs = <double>[];
  late final List<_CardData> _cards;

  /// 用 Timer 而不是 Ticker 驱动滚动：Ticker 依赖帧调度，实测在本页不推进
  /// （表头停在 0.0s、列表不动）；Timer 只看墙钟，稳定推进，jumpTo 自己会请求重绘。
  Timer? _driver;
  Timer? _deadline;
  final Stopwatch _wall = Stopwatch()..start();
  Duration _lastDrive = Duration.zero;
  double _offset = 0;
  int _dir = 1;
  int _ticks = 0;
  bool _reported = false;
  double _captureSeconds = 0;

  /// 预热（建缓存、录 Picture）+ 采集窗口。到点无条件出结果并退出：
  ///
  /// 早先版本靠「累计帧数到 90 再计 10 秒」触发，一旦 timings 回调不送货就永远不出结果，
  /// 表现为「进程活着但什么都不打印」。改成墙钟定时，采集是否有帧另在结果里标注。
  static const Duration _warmup = Duration(seconds: 2);
  static const Duration _total = Duration(seconds: 2 + kPerfSeconds);

  @override
  void initState() {
    super.initState();
    _cards = _buildCards(widget.content);
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _driver = Timer.periodic(
      const Duration(milliseconds: 8),
      (_) => _drive(),
    );
    _deadline = Timer(_total, () {
      if (_reported) return;
      _reported = true;
      _report();
    });
  }

  @override
  void dispose() {
    _driver?.cancel();
    _deadline?.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _controller.dispose();
    super.dispose();
  }

  /// 取 120 个**互不相同**的条目：id 不同 → 种子不同 → 120 张各录一次 Picture，
  /// 正好压在 LRU 上限 200 以内，能真实触发缓存命中与淘汰。
  List<_CardData> _buildCards(ContentBundle content) {
    final List<_CardData> out = <_CardData>[];
    for (final Generator g in content.generators) {
      out.add(_CardData(id: g.id, name: g.name, era: g.era, visual: g.visual));
    }
    for (final Node n in content.nodes) {
      if (out.length >= kPerfCards) break;
      out.add(_CardData(id: n.id, name: n.name, era: n.era, visual: n.visual));
    }
    return out.take(kPerfCards).toList();
  }

  void _drive() {
    final Duration now = _wall.elapsed;
    final double dt = _lastDrive == Duration.zero
        ? 0.008
        : (now - _lastDrive).inMicroseconds / 1e6;
    _lastDrive = now;
    final double step = dt.clamp(0.0, 1 / 15);

    // 采集窗口以墙钟计（不含预热），与帧是否送达无关
    final bool capturing = now > _warmup;
    if (capturing) {
      _captureSeconds = (now - _warmup).inMilliseconds / 1000.0;
    }

    // 首帧时 position 已 attach 但还没有内容维度，maxScrollExtent 会抛 null；
    // 必须等 hasContentDimensions 为真再滚（实测不加这句会在第一帧崩掉）。
    if (_controller.hasClients && _controller.position.hasContentDimensions) {
      final double max = _controller.position.maxScrollExtent;
      if (max > 0) {
        _offset += _dir * kPerfVelocity * step;
        if (_offset >= max) {
          _offset = max;
          _dir = -1;
        } else if (_offset <= 0) {
          _offset = 0;
          _dir = 1;
        }
        _controller.jumpTo(_offset);
      }
    }

    // 表头每 ~200ms 刷一次（F1 的读数要动，但不能每 8ms 重建整棵树）
    _ticks++;
    if (_ticks % 25 == 0 && mounted) setState(() {});
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final FrameTiming t in timings) {
      _frameMs.add(t.totalSpan.inMicroseconds / 1000.0);
    }
  }

  void _report() {
    // 预热按帧丢弃；帧数不足预热长度时整体作废（说明 timings 没送货）
    List<double> used = _frameMs.length > kPerfWarmupFrames
        ? (_frameMs.skip(kPerfWarmupFrames).toList()..sort())
        : <double>[];
    final bool hasData = used.isNotEmpty;
    if (!hasData && _frameMs.isNotEmpty) {
      used = List<double>.of(_frameMs)..sort();
    }
    final double avg = used.isEmpty
        ? 0
        : used.fold<double>(0, (double a, double b) => a + b) / used.length;
    final double p95 = used.isEmpty
        ? 0
        : used[(used.length * 0.95).floor().clamp(0, used.length - 1)];
    final double p99 = used.isEmpty
        ? 0
        : used[(used.length * 0.99).floor().clamp(0, used.length - 1)];

    final List<String> lines = <String>[
      '=== PERF_SCROLL_RESULT ===',
      'cards        : ${_cards.length}',
      'portrait_dp  : 96',
      'window_s     : ${_captureSeconds.toStringAsFixed(1)}',
      'frames_total : ${_frameMs.length}',
      'frames_used  : ${used.length} (warmup $kPerfWarmupFrames dropped)',
      'avg_ms       : ${avg.toStringAsFixed(2)}',
      'p95_ms       : ${p95.toStringAsFixed(2)}',
      'p99_ms       : ${p99.toStringAsFixed(2)}',
      'fps_from_avg : ${avg > 0 ? (1000 / avg).toStringAsFixed(1) : 'n/a'}',
      'verdict_16ms : ${used.isEmpty ? 'NO_TIMINGS' : (avg <= 16.0 ? 'PASS' : 'FAIL')}',
      '=== END ===',
    ];
    for (final String l in lines) {
      stdout.writeln(l);
    }
    stdout.flush();

    if (_perfOut.isNotEmpty) {
      try {
        final File f = File(_perfOut);
        f.parent.createSync(recursive: true);
        f.writeAsStringSync('${lines.join('\n')}\n');
      } catch (e) {
        stdout.writeln('PERF_OUT 写入失败: $e');
      }
    }

    Timer(const Duration(milliseconds: 300), () => exit(used.isEmpty ? 2 : 0));
  }

  @override
  Widget build(BuildContext context) {
    final Tokens t = widget.tokens;
    return Scaffold(
      backgroundColor: t.bg,
      body: Column(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: BoxDecoration(
              color: t.surface,
              border: Border(bottom: BorderSide(color: t.line)),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  'U8 · ${_cards.length} 张渐变肖像卡 · 滚动采集',
                  style: t.styles['label']!.copyWith(color: t.textSecondary),
                ),
                const Spacer(),
                Text(
                  '${_captureSeconds.toStringAsFixed(1)}s / ${kPerfSeconds}s',
                  style: t.numeric(t.styles['label']!).copyWith(
                    color: t.protoplasm,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _controller,
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemExtent: 112,
              itemCount: _cards.length,
              itemBuilder: (BuildContext context, int i) =>
                  _card(t, _cards[i]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(Tokens t, _CardData c) {
    final Color accent = t.accentOf(c.era);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        // 渐变卡面：L2 的径向渐变在肖像内部，卡面本身也给一层线性渐变，
        // 让每张卡都是「带渐变的」，而不是纯色块上贴一个图
        gradient: LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: <Color>[
            accent.withValues(alpha: 0.16),
            t.surface,
          ],
        ),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Row(
        children: <Widget>[
          CellPortrait(
            id: c.id,
            visual: c.visual,
            size: 88,
            time: 0.4,
            lod: PortraitLod.high,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.styles['title']!.copyWith(color: t.textPrimary),
                ),
                const SizedBox(height: 4),
                Text(
                  '${c.id} · era ${c.era} · ${c.visual.form.name}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.numeric(t.styles['label']!).copyWith(
                    color: t.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CardData {
  const _CardData({
    required this.id,
    required this.name,
    required this.era,
    required this.visual,
  });

  final String id;
  final String name;
  final int era;
  final PortraitVisual visual;
}
