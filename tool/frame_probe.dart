// 文件路径: tool/frame_probe.dart
// 目的: 阶段 0 帧时间探针 —— 500 个随机速度、边界反弹的圆点，1280x720，零外部依赖。
// 用法: flutter run -d windows --profile -t tool/frame_probe.dart
//       Windows runner 默认窗口即 1280x720（windows/runner/main.cpp 中 Size(1280, 720)），
//       故无需引入 window_manager 等第三方包，满足「零依赖」。
// 输出: 采集 20 秒，丢弃前 90 帧预热，打印帧数 / 平均帧时间 / P95 / P99 / 折算 FPS，然后自行退出。

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

const int kDotCount = 500;
const int kWarmupFrames = 90;
const Duration kCaptureWindow = Duration(seconds: 20);

void main() {
  runApp(const ProbeApp());
}

class ProbeApp extends StatelessWidget {
  const ProbeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ProbePage(),
    );
  }
}

class ProbePage extends StatefulWidget {
  const ProbePage({super.key});

  @override
  State<ProbePage> createState() => _ProbePageState();
}

class _Ball {
  _Ball(Random r, Size size)
      : x = r.nextDouble() * size.width,
        y = r.nextDouble() * size.height,
        vx = (r.nextDouble() * 2 - 1) * 260,
        vy = (r.nextDouble() * 2 - 1) * 260,
        radius = 3 + r.nextDouble() * 4,
        tint = r.nextDouble();

  double x;
  double y;
  double vx;
  double vy;
  final double radius;
  final double tint;

  void step(double dt, Size size) {
    if (size.width <= radius * 2 || size.height <= radius * 2) return;
    x += vx * dt;
    y += vy * dt;
    if (x < radius) {
      x = radius;
      vx = -vx;
    } else if (x > size.width - radius) {
      x = size.width - radius;
      vx = -vx;
    }
    if (y < radius) {
      y = radius;
      vy = -vy;
    } else if (y > size.height - radius) {
      y = size.height - radius;
      vy = -vy;
    }
  }
}

class _DotPainter extends CustomPainter {
  _DotPainter(this.balls, this.colors);

  final List<_Ball> balls;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()..style = PaintingStyle.fill;
    for (int i = 0; i < balls.length; i++) {
      final _Ball b = balls[i];
      canvas.drawCircle(Offset(b.x, b.y), b.radius, paint..color = colors[i]);
    }
  }

  @override
  bool shouldRepaint(covariant _DotPainter oldDelegate) => true;
}

class _ProbePageState extends State<ProbePage>
    with SingleTickerProviderStateMixin {
  final Random _random = Random(20261127);
  final List<_Ball> _balls = <_Ball>[];
  final List<Color> _colors = <Color>[];
  final List<double> _frameMs = <double>[];
  final Stopwatch _wall = Stopwatch()..start();

  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  Size _size = Size.zero;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void dispose() {
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    _ticker?.dispose();
    super.dispose();
  }

  void _ensureBalls(Size size) {
    if (size == _size || size.isEmpty) return;
    _size = size;
    _balls
      ..clear()
      ..addAll(List<_Ball>.generate(kDotCount, (_) => _Ball(_random, size)));
    _colors
      ..clear()
      ..addAll(
        _balls.map((_Ball b) {
          final int g = (150 + b.tint * 80).round();
          return Color.fromARGB(255, 90, g, 200 - (b.tint * 60).round());
        }),
      );
  }

  void _onTick(Duration elapsed) {
    final double dt = _lastTick == Duration.zero
        ? 1 / 60
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final double clamped = dt.clamp(0.0, 1 / 15);

    setState(() {
      for (final _Ball b in _balls) {
        b.step(clamped, _size);
      }
    });

    if (!_reported && _wall.elapsed > kCaptureWindow) {
      _reported = true;
      _report();
    }
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final FrameTiming t in timings) {
      _frameMs.add(t.totalSpan.inMicroseconds / 1000.0);
    }
  }

  void _report() {
    final List<double> span = _frameMs.skip(kWarmupFrames).toList()..sort();
    if (span.isEmpty) {
      stdout.writeln('FRAME_PROBE_RESULT empty');
      exit(2);
    }
    final double sum = span.fold<double>(0, (double a, double b) => a + b);
    final double avg = sum / span.length;
    final double p95 =
        span[(span.length * 0.95).floor().clamp(0, span.length - 1)];
    final double p99 =
        span[(span.length * 0.99).floor().clamp(0, span.length - 1)];

    stdout.writeln('=== FRAME_PROBE_RESULT ===');
    stdout.writeln('dots         : $kDotCount');
    stdout.writeln('surface      : ${_size.width.toStringAsFixed(0)}x'
        '${_size.height.toStringAsFixed(0)} logical');
    stdout.writeln('frames_total : ${_frameMs.length}');
    stdout.writeln(
        'frames_used  : ${span.length} (warmup $kWarmupFrames dropped)');
    stdout.writeln('avg_ms       : ${avg.toStringAsFixed(2)}');
    stdout.writeln('p95_ms       : ${p95.toStringAsFixed(2)}');
    stdout.writeln('p99_ms       : ${p99.toStringAsFixed(2)}');
    stdout.writeln('fps_from_avg : ${(1000 / avg).toStringAsFixed(1)}');
    stdout.writeln('verdict_16ms : ${avg <= 16.0 ? 'PASS' : 'FAIL'}');
    stdout.writeln('=== END ===');
    stdout.flush();

    Timer(const Duration(milliseconds: 500), () => exit(0));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0F14),
      body: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) {
          final Size size = Size(c.maxWidth, c.maxHeight);
          _ensureBalls(size);
          return Stack(
            children: <Widget>[
              Positioned.fill(
                child: CustomPaint(
                  painter: _DotPainter(_balls, _colors),
                  isComplex: true,
                  willChange: true,
                ),
              ),
              Positioned(
                left: 12,
                top: 12,
                child: Text(
                  'probe · ${_balls.length} dots · ${_wall.elapsed.inSeconds}s'
                  ' / ${kCaptureWindow.inSeconds}s',
                  style: const TextStyle(
                    color: Color(0xFF93A1AE),
                    fontSize: 12,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
