/// 开局动画 / 开场介绍（v1.5）。
///
/// 用本作自有的「科研档案 / 观测日志」框架，不做旁白人格（L4/L2 强制）：
/// 玩家是显微观测仪的操作者，开场是档案第 000 页 —— 仪器通电、样本落片、
/// 记录开始。文案全部自写，单条 ≤60 字，不出现第二人称引导墙。
///
/// 只在真正的新存档（lastSeenEpochMs == 0）显示；不改 SaveV1 schema，
/// 也不碰 onboardingDone（那是 S8 两步引导的标记，两者互不干扰）。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart' hide Curves;

import '../l10n/l10n.dart';
import '../painting/cell_portrait.dart';
import '../theme/tokens.dart';

final List<String> _kIntroLines = <String>[
  tr('观测台已通电。载玻片上落下第一滴样本。'),
  tr('原生质在视野里缓慢收缩——生命层的起始读数。'),
  tr('触碰样本，档案就开始记录。'),
];

/// 首屏门卫：新存档才叠开场层，关掉后不再出现（本次进程内）。
class IntroGate extends StatefulWidget {
  const IntroGate({
    super.key,
    required this.child,
    required this.tokens,
    required this.firstRun,
    required this.reducedMotion,
  });

  final Widget child;
  final Tokens tokens;
  final bool firstRun;
  final bool reducedMotion;

  @override
  State<IntroGate> createState() => _IntroGateState();
}

class _IntroGateState extends State<IntroGate> {
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    _showing = widget.firstRun;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        widget.child,
        if (_showing)
          Positioned.fill(
            child: IntroOverlay(
              tokens: widget.tokens,
              reducedMotion: widget.reducedMotion,
              onDone: () => setState(() => _showing = false),
            ),
          ),
      ],
    );
  }
}

/// 包在首屏外的开场层：动画结束后点「开始观测」/「跳过」即消失。
class IntroOverlay extends StatefulWidget {
  const IntroOverlay({
    super.key,
    required this.tokens,
    required this.onDone,
    required this.reducedMotion,
  });

  final Tokens tokens;
  final VoidCallback onDone;
  final bool reducedMotion;

  @override
  State<IntroOverlay> createState() => _IntroOverlayState();
}

class _IntroOverlayState extends State<IntroOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 安全兜底：即使 Ticker 因为任何原因没有推进（安卓真机上出现过整屏
  /// 全黑、也没有可点按钮，等于卡死在开场），2.4 秒后也强制推到终态，
  /// 让标题、文案与按钮一定可见可点。
  Timer? _safety;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 1900),
    );
    if (widget.reducedMotion) {
      _controller.value = 1;
    } else {
      _controller.forward();
      _safety = Timer(const Duration(milliseconds: 2400), () {
        if (mounted && _controller.value < 1) _controller.value = 1;
      });
    }
  }

  @override
  void dispose() {
    _safety?.cancel();
    _controller.dispose();
    super.dispose();
  }

  double _phase(double begin, double end) => CurvedAnimation(
    parent: _controller,
    curve: Interval(begin, end, curve: Curves.easeOutCubic),
  ).value;

  @override
  Widget build(BuildContext context) {
    final Tokens t = widget.tokens;

    return AnimatedBuilder(
      animation: _controller,
      builder: (BuildContext context, Widget? child) {
        // v1.13.3 关键修复：四个阶段的进度必须**在 builder 里**算。
        // 之前写在 AnimatedBuilder 外面，AnimatedBuilder 只重建它自己的
        // builder 子树，外面那几个 double 永远停在首帧的 0 —— 于是开场层
        // 一直是全黑（标题/文案/按钮 opacity 全 0、按钮还被 IgnorePointer
        // 挡住），安卓新玩家直接卡死在开场。这是本轮「开场黑屏」的根因。
        final double cell = _phase(0.0, 0.32);
        final double head = _phase(0.24, 0.56);
        final double body = _phase(0.48, 0.86);
        final double action = _phase(0.80, 1.0);
        return Scaffold(
          backgroundColor: t.bg,
          // v1.13.3：整屏可点。安卓真机上出现过「开场一直黑屏且没有可点
          // 按钮」导致进不去游戏的情况；现在任何一次轻触都等于「开始观测」，
          // 不依赖动画是否播完、也不依赖按钮是否已经淡入。
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onDone,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        Transform.scale(
                          scale: 0.55 + 0.45 * cell,
                          child: Opacity(
                            opacity: cell,
                            child: CellPortrait(
                              id: 'intro-sample',
                              visual: PortraitVisual.fallback,
                              size: 132,
                              time: _controller.value * 1.9,
                              highlight: true,
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Opacity(
                          opacity: head,
                          child: Column(
                            children: <Widget>[
                              Text(
                                tr('显微纪元'),
                                style: t.styles['display']!.copyWith(
                                  color: t.textPrimary,
                                  letterSpacing: 2,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                tr('观测档案 · 第 000 页'),
                                style: t
                                    .numeric(t.styles['label']!)
                                    .copyWith(color: t.protoplasm),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 26),
                        Opacity(
                          opacity: body,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              for (final String line
                                  in _kIntroLines) ...<Widget>[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      '· ',
                                      style: t.styles['body']!.copyWith(
                                        color: t.protoplasm,
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        line,
                                        style: t.styles['body']!.copyWith(
                                          color: t.textSecondary,
                                          height: 1.55,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        // v1.13.3：常驻的「轻触」提示 —— 新玩家第一眼就该知道
                        // 这一步只是点一下，而不是等动画播完去找按钮。
                        Text(
                          tr('轻触任意处开始观测'),
                          style: t.styles['label']!.copyWith(
                            color: t.textSecondary.withValues(alpha: 0.85),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Opacity(
                          opacity: action,
                          child: IgnorePointer(
                            ignoring: action < 0.9,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                TextButton(
                                  onPressed: widget.onDone,
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 22,
                                      vertical: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    side: BorderSide(
                                      color: t.protoplasm.withValues(
                                        alpha: 0.6,
                                      ),
                                    ),
                                  ),
                                  child: Text(
                                    tr('开始观测'),
                                    style: t.styles['label']!.copyWith(
                                      color: t.protoplasm,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                TextButton(
                                  onPressed: widget.onDone,
                                  child: Text(
                                    tr('跳过'),
                                    style: t.styles['label']!.copyWith(
                                      color: t.textDisabled,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
