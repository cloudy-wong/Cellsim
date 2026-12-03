// U4 帧时间探针：500 个真实 CellPortrait 图元的平均帧时间是否 ≤16ms。
//
// 为什么不改 lib/：U4 判据要的是「主界面视口里 500 个真实图元」这一负载，
// 而主界面同屏上限只有 40/64/110（lib/ui/sim_screen.dart:332），
// 永远到不了 500。所以只能用独立探针复刻这条负载。
//
// 用法（必须 profile 模式，debug 是 JIT，数字不可采信）：
//   flutter run -d windows --profile -t tool/u4_probe.dart
//
// 自检开关（每个都在输出里留了对照数字）：
//   COUNT=N         图元数量，默认 500
//   COLUMNS=N       网格列数，默认 40（决定每个图元的绘制尺寸）
//   PLAIN=1         只画纯色圆，不走 CellPortrait —— 环境基线
//   GAME=1          复刻主界面真实布局（尺寸按视口宽度算），与 COUNT 配合用
//   GAME_LAYER=0    GAME 模式下不套每图元的 saveLayer（对照用）
//   LOD=0           medium LOD，关闭 L7 外发光模糊 —— 定位帧时间花在哪一层
//   DISTINCT_IDS=0  所有图元共用一个 id（缓存全命中）—— 隔离「Picture 重录」成本
//
// 输出以 `=== U4_PROBE_RESULT ===` 开头，末行 verdict_16ms 给出 PASS/FAIL。

import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Colors;
import 'package:sim_core/sim_core.dart';

import 'package:cellsim/painting/cell_portrait.dart';

/// 配置读取：**先看环境变量，再看编译期 --dart-define**。
///
/// 这样一次 `flutter build` 就能跑多档（A4 要 20/50/100/500 × 四种 LOD），
/// 不必每档重编一次。
String _cfg(String name) {
  final String? env = Platform.environment[name];
  if (env != null && env.isNotEmpty) return env;
  return String.fromEnvironment(name);
}

/// 图元数量（U4 规定 500）。
final int kElementCount = int.tryParse(_cfg('COUNT')) ?? 500;

/// 网格列数（决定每个图元的绘制尺寸）。
final int kColumns = int.tryParse(_cfg('COLUMNS')) ?? 40;

/// 丢弃的预热帧数。首次绘制要建 Picture，冷帧不代表稳态。
const int kWarmupFrames = 20;

/// 采样时长（秒）。
const int kCaptureSeconds = 40;


/// 1=high LOD（含 L7 外发光模糊），0=medium LOD（关闭外发光）。
const String _lodRaw = String.fromEnvironment('LOD');
final bool _lodHigh = (_lodRaw != '0');

/// 1=只画简单填充圆，不走 CellPortrait（环境基线对照）。
const String _plainRaw = String.fromEnvironment('PLAIN');
final bool _plainMode = (_plainRaw == '1');

/// 1=每个图元用不同 id（触发 LRU 淘汰），0=共用 id（缓存全命中）。
const String _distinctRaw = String.fromEnvironment('DISTINCT_IDS');
final bool _distinctIds = (_distinctRaw != '0');

/// 1=复刻主界面真实布局（尺寸按视口宽度算，非等分网格）。
const String _gameRaw = String.fromEnvironment('GAME');
final bool _gameMode = (_gameRaw == '1');

/// GAME 模式下是否复刻**修法前**的每图元 saveLayer（默认关，已改渲染路径）。
/// 需要复现历史基线时传 GAME_LAYER=1。
const String _gameLayerRaw = String.fromEnvironment('GAME_LAYER');
final bool _gameSaveLayer = (_gameLayerRaw == '1');

/// 1=完整复刻修法前的路径（saveLayer + 全量 high LOD），用于与历史数字对照。
/// 默认 0：测的是当前 lib/ 真正跑的渲染路径。
const String _legacyRaw = String.fromEnvironment('LEGACY');
final bool _legacyMode = (_legacyRaw == '1');

/// 画布尺寸。默认 1264×681（整窗）。真实主界面的视口比整窗小，
/// 且图元尺寸是按**视口宽度**算的，所以窗口大小直接决定绘制成本。
const String _widthRaw = String.fromEnvironment('WIDTH');
const String _heightRaw = String.fromEnvironment('HEIGHT');
final double kCanvasW = double.tryParse(_widthRaw) ?? 1264;
final double kCanvasH = double.tryParse(_heightRaw) ?? 681;

/// 强制 LOD（high/medium/low/minimal），不传则走 lib/ 的 lodForCount 口径。
/// 用于定位各档成本；不影响正式游戏。
final String _forceLodRaw = _cfg('FORCE_LOD');
PortraitLod? _forcedLod() {
  switch (_forceLodRaw) {
    case 'high':
      return PortraitLod.high;
    case 'medium':
      return PortraitLod.medium;
    case 'low':
      return PortraitLod.low;
    case 'minimal':
      return PortraitLod.minimal;
    default:
      return null;
  }
}

/// 结果落盘路径。
///
/// profile 模式下应用的 stdout 不稳定地回传到 `flutter run` 终端
/// （docs/u8-scroll.md 踩过这个坑），所以结果必须写文件，
/// 否则偶尔会整段丢失，只剩一个非零退出码。
const String _outRaw = String.fromEnvironment('PERF_OUT');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final List<PortraitVisual> visuals = await _loadVisuals();

  runApp(_ProbeApp(visuals: visuals));
}

/// 从真实内容里取图元外观 —— 必须用内容里的真条目，
/// 不能拿构造出来的假 visual 代替（那测的不是游戏会画的东西）。
Future<List<PortraitVisual>> _loadVisuals() async {
  final String root = Directory.current.path;
  String read(String name) =>
      File('$root/assets/content/$name').readAsStringSync();

  final ContentBundle bundle = ContentBundle.parse(
    erasSource: read('eras.json'),
    generatorsSource: read('generators.json'),
    nodesSource: read('nodes.json'),
    achievementsSource: read('achievements.json'),
  );

  return <PortraitVisual>[
    for (final Generator g in bundle.generators) g.visual,
    for (final Node n in bundle.nodes) n.visual,
  ];
}

class _ProbeApp extends StatefulWidget {
  const _ProbeApp({required this.visuals});

  final List<PortraitVisual> visuals;

  @override
  State<_ProbeApp> createState() => _ProbeAppState();
}

class _ProbeAppState extends State<_ProbeApp> {
  final List<double> _wallMs = <double>[];
  final Stopwatch _wall = Stopwatch()..start();
  Ticker? _ticker;
  bool _reported = false;
  int _tickCount = 0;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _ticker = Ticker(_onTick)..start();
  }

  @override
  void dispose() {
    _ticker?.dispose();
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    super.dispose();
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final FrameTiming ft in timings) {
      _wallMs.add(ft.totalSpan.inMicroseconds / 1000.0);
    }
  }

  void _onTick(Duration elapsed) {
    _tickCount++;
    setState(() {});
    if (!_reported && _wall.elapsed.inSeconds >= kCaptureSeconds) {
      _reported = true;
      _report();
    }
  }

  void _report() {
    final List<double> used = _wallMs.length > kWarmupFrames
        ? _wallMs.skip(kWarmupFrames).toList()
        : _wallMs;

    final StringBuffer sb = StringBuffer();
    void w(String line) {
      sb.writeln(line);
      stdout.writeln(line);
    }

    w('=== U4_PROBE_RESULT ===');
    w('elements      : $kElementCount');
    w('render path   : ${_legacyMode ? "legacy(saveLayer+high)" : "current(lodForCount)"}');
    w('ticks         : $_tickCount');
    w(
      'painted       : ${_PortraitPainter.paintCalls} '
      '(${_PortraitPainter.frameCalls} frames × $kElementCount)',
    );
    w(
      'canvas w/h    : ${_PortraitPainter.lastCanvasW.toStringAsFixed(1)}/'
      '${_PortraitPainter.lastCanvasH.toStringAsFixed(1)}',
    );
    w('frames_used   : ${used.length} (warmup $kWarmupFrames dropped)');

    if (used.isEmpty) {
      w('NO_TIMINGS');
      w('=== END ===');
      _flush(sb);
      exit(2);
    }

    final List<double> sorted = List<double>.of(used)..sort();
    final double avg =
        sorted.fold<double>(0, (double a, double b) => a + b) / sorted.length;
    final double p95 =
        sorted[(sorted.length * 0.95).floor().clamp(0, sorted.length - 1)];
    final double p99 =
        sorted[(sorted.length * 0.99).floor().clamp(0, sorted.length - 1)];

    w('avg_ms        : ${avg.toStringAsFixed(2)}');
    w('p95_ms        : ${p95.toStringAsFixed(2)}');
    w('p99_ms        : ${p99.toStringAsFixed(2)}');
    w('fps_from_avg  : ${(1000 / avg).toStringAsFixed(1)}');
    w('paint_avg_ms  : ${_PortraitPainter.avgPaintMs.toStringAsFixed(2)}');
    w(
      'cache_size    : ${PortraitCache.size} (LRU cap ${PortraitCache.capacity})',
    );
    w('verdict_16ms  : ${avg <= 16.0 ? 'PASS' : 'FAIL'}');
    w('=== END ===');
    _flush(sb);
    Timer(const Duration(milliseconds: 300), () => exit(avg <= 16.0 ? 0 : 1));
  }

  /// 落盘。路径为空时只写 stdout。
  void _flush(StringBuffer sb) {
    if (_outRaw.isNotEmpty) {
      try {
        File(_outRaw).writeAsStringSync(sb.toString());
      } catch (_) {
        // 落盘失败不掩盖测量结果，stdout 里已有完整内容
      }
    }
    stdout.flush();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF101820),
        child: Center(
          child: SizedBox(
            width: kCanvasW,
            height: kCanvasH,
            child: CustomPaint(painter: _PortraitPainter(widget.visuals)),
          ),
        ),
      ),
    );
  }
}

/// 每帧重画全部图元，并测量两段成本：
///   1) paint_avg_ms —— Dart 侧录制/调用成本
///   2) avg_ms       —— 整帧时间（含 GPU 光栅化）
class _PortraitPainter extends CustomPainter {
  _PortraitPainter(this.visuals);

  final List<PortraitVisual> visuals;

  static int paintCalls = 0;
  static int frameCalls = 0;
  static double avgPaintMs = 0;
  static double lastPaintMs = 0;
  static double lastCanvasW = 0;
  static double lastCanvasH = 0;
  static int _paintSamples = 0;

  @override
  void paint(Canvas canvas, Size size) {
    final Stopwatch sw = Stopwatch()..start();
    paintCalls += kElementCount;
    frameCalls++;
    lastCanvasW = size.width;
    lastCanvasH = size.height;

    // GAME=1：复刻主界面图元布局 —— 尺寸按视口宽度算（0.030 + 0.055·depth），
    // depth 决定大小与视差。用来区分「500 个的规格场景不达标」与
    // 「实际游戏（同屏 ≤110 个）卡不卡」。
    //
    // 关键：主界面每个图元外面还套了一层 saveLayer
    // （lib/ui/sim_screen.dart:1978，白色 alpha 0.35+0.65·depth），
    // 这一层离屏渲染是真实成本，必须一起复刻，否则测出来的数字偏乐观。
    if (_gameMode) {
      final List<PortraitVisual> vs = visuals;
      for (int i = 0; i < kElementCount; i++) {
        final double depth = (i % 11) / 10.0;
        final double base =
            (size.width * (0.030 + 0.055 * depth)).clamp(16.0, 120.0);
        final double u = ((i * 137) % 1000) / 1000.0;
        final double v = ((i * 311) % 1000) / 1000.0;
        final Rect box = Rect.fromCenter(
          center: Offset(
            0.04 * size.width + u * size.width * 0.90,
            0.08 * size.height + v * size.height * 0.84,
          ),
          width: base,
          height: base,
        );
        if (_legacyMode || _gameSaveLayer) {
          canvas.saveLayer(
            box.inflate(12),
            Paint()
              ..color = Color.fromARGB(
                (255 * (0.35 + 0.65 * depth)).round(),
                255,
                255,
                255,
              ),
          );
        }
        PortraitPainter.paint(
          canvas,
          box,
          vs[i % vs.length],
          id: 'u4.$i',
          time: 0.4,
          lod: _forcedLod() ??
              (_legacyMode
                  ? PortraitLod.high
                  : (_lodHigh
                      ? lodForCount(kElementCount, depth)
                      : PortraitLod.medium)),
        );
        if (!_legacyMode) {
          // 与 lib/ui/sim_screen.dart 一致：白色 alpha 叠底直接画，不再 saveLayer。
          canvas.drawOval(
            box,
            Paint()..color = Colors.white.withValues(alpha: 0.03 + 0.05 * depth),
          );
        }
        if (_legacyMode || _gameSaveLayer) canvas.restore();
      }
      sw.stop();
      lastPaintMs = sw.elapsedMicroseconds / 1000.0;
      _paintSamples++;
      avgPaintMs += (lastPaintMs - avgPaintMs) / _paintSamples;
      return;
    }

    final double cell = size.width / kColumns;
    final double d = cell * 0.92;

    // PLAIN=1：只画简单填充圆，不走 CellPortrait。用于对比「环境本身慢」
    // 与「CellPortrait 渲染慢」两种情况。
    if (_plainMode) {
      final Paint p = Paint()..color = const Color(0xFF46C2B0);
      for (int i = 0; i < kElementCount; i++) {
        final int row = i ~/ kColumns;
        final int col = i % kColumns;
        canvas.drawCircle(
          Offset((col + 0.5) * cell, (row + 0.5) * cell),
          d * 0.4,
          p,
        );
      }
      sw.stop();
      lastPaintMs = sw.elapsedMicroseconds / 1000.0;
      _paintSamples++;
      avgPaintMs += (lastPaintMs - avgPaintMs) / _paintSamples;
      return;
    }

    for (int i = 0; i < kElementCount; i++) {
      final int row = i ~/ kColumns;
      final int col = i % kColumns;
      final Rect box = Rect.fromCenter(
        center: Offset((col + 0.5) * cell, (row + 0.5) * cell),
        width: d,
        height: d,
      );
      PortraitPainter.paint(
        canvas,
        box,
        visuals[i % visuals.length],
        // DISTINCT_IDS=0 时所有图元共用一个 id（缓存全命中），
        // 用于隔离「Picture 重录」与「绘制本身」两种成本。
        id: _distinctIds ? 'u4.$i' : 'u4.shared',
        time: 0.4,
        lod: _forcedLod() ??
            (_legacyMode
                ? PortraitLod.high
                : (_lodHigh
                    ? lodForCount(kElementCount, (i % 11) / 10.0)
                    : PortraitLod.medium)),
      );
    }

    sw.stop();
    lastPaintMs = sw.elapsedMicroseconds / 1000.0;
    _paintSamples++;
    avgPaintMs += (lastPaintMs - avgPaintMs) / _paintSamples;
  }

  @override
  bool shouldRepaint(covariant _PortraitPainter oldDelegate) => true;
}
