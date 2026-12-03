/// 阶段 6 · G2：两个 Fragment shader 的加载与绘制入口。
///
/// 设计约束：
/// 1. 只做渲染与表现，不动内容表（M7）与内核。
/// 2. 加载失败时静默降级到静态渐变 —— 老 GPU / 无 shader 支持时游戏仍可玩。
/// 3. `uTime` 在减弱动效时冻结为 0，画面静止（§UI §8 只保留五种动效）。
/// 4. P5：shader 只在 expanded 断点且未减弱动效时启用；compact/medium 用静态渐变。
library;

import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// shader 失败时的降级标记，避免每帧重试 fromAsset。
enum ShaderState { unloaded, ready, unavailable }

class EffectShaders {
  EffectShaders._();

  static ui.FragmentProgram? _cytoplasm;
  static ui.FragmentProgram? _particles;
  // 复用 shader 实例：每帧只更新 uniforms，不重新创建对象。
  static ui.FragmentShader? _cytoInstance;
  static ui.FragmentShader? _particleInstance;
  static ShaderState _cytoState = ShaderState.unloaded;
  static ShaderState _particleState = ShaderState.unloaded;

  /// 在 runApp 之前调用一次；不阻塞首屏超过一个 asset 读取。
  static Future<void> preload() async {
    if (_cytoState == ShaderState.unloaded) {
      try {
        _cytoplasm = await ui.FragmentProgram.fromAsset(
          'shaders/cytoplasm.frag',
        );
        _cytoState = ShaderState.ready;
      } catch (_) {
        _cytoState = ShaderState.unavailable;
      }
    }
    if (_particleState == ShaderState.unloaded) {
      try {
        _particles = await ui.FragmentProgram.fromAsset(
          'shaders/particle_field.frag',
        );
        _particleState = ShaderState.ready;
      } catch (_) {
        _particleState = ShaderState.unavailable;
      }
    }
  }

  static bool get cytoplasmReady => _cytoState == ShaderState.ready;
  static bool get particleReady => _particleState == ShaderState.ready;

  /// uniform 索引按 GLSL 声明顺序：uSize(0,1) / uTime(2) / uAccent(3,4,5)。
  static ui.FragmentShader? cytoplasm({
    required Size size,
    required double time,
    required Color accent,
  }) {
    final ui.FragmentProgram? p = _cytoplasm;
    if (p == null) return null;
    final ui.FragmentShader s = (_cytoInstance ??= p.fragmentShader())
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, time)
      ..setFloat(3, accent.r)
      ..setFloat(4, accent.g)
      ..setFloat(5, accent.b);
    return s;
  }

  /// uniform 索引：uSize(0,1) / uTime(2) / uAccent(3,4,5) / uIntensity(6)。
  static ui.FragmentShader? particleField({
    required Size size,
    required double time,
    required Color accent,
    double intensity = 1,
  }) {
    final ui.FragmentProgram? p = _particles;
    if (p == null) return null;
    final ui.FragmentShader s = (_particleInstance ??= p.fragmentShader())
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, time)
      ..setFloat(3, accent.r)
      ..setFloat(4, accent.g)
      ..setFloat(5, accent.b)
      ..setFloat(6, intensity);
    return s;
  }
}

/// S5 奇点弹窗背景：粒子场随 uTime 缓慢旋转；减弱动效时冻结为 0。
/// shader 不可用时什么都不画，弹窗退回纯 surface 底色。
class ParticleFieldPainter extends CustomPainter {
  const ParticleFieldPainter({
    required this.time,
    required this.accent,
    required this.animate,
  });

  final double time;
  final Color accent;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final ui.FragmentShader? shader = EffectShaders.particleField(
      size: size,
      time: animate ? time : 0,
      accent: accent,
    );
    if (shader == null) return;
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant ParticleFieldPainter old) => true;
}
