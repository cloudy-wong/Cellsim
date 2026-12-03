#version 320 es

// 阶段 6 · G2 奇点粒子场 shader（S5 奇点页的可选实现）。
// 风格：向事件视界下落的稀疏亮点 + 吸积盘辉光；全部程序化，无贴图。
// 减弱动效开启时不推进 uTime，画面静止。

#include <flutter/runtime_effect.glsl>

precision mediump float;

uniform vec2 uSize;
uniform float uTime;
uniform vec3 uAccent;
uniform float uIntensity;

out vec4 fragColor;

float hash(float n) {
  return fract(sin(n * 91.3458) * 47453.5453);
}

void main() {
  vec2 px = FlutterFragCoord().xy;
  vec2 uv = px / max(uSize, vec2(1.0));
  vec2 p = (uv - vec2(0.5)) * vec2(uSize.x / max(uSize.y, 1.0), 1.0);
  float r = length(p);
  float a = atan(p.y, p.x);

  // 吸积盘：扁椭圆 + 缓慢自转的条纹。
  float disk = exp(-pow(abs(p.y) * 3.2, 2.0)) * exp(-pow((r - 0.24) * 4.0, 2.0));
  float swirl = 0.5 + 0.5 * sin(a * 7.0 - uTime * 1.6 + r * 18.0);
  float ring = disk * (0.45 + 0.55 * swirl);

  // 事件视界：中心压暗，边缘一圈冷光。
  float hole = 1.0 - smoothstep(0.075, 0.12, r);
  float rim = smoothstep(0.075, 0.10, r) * (1.0 - smoothstep(0.12, 0.17, r));

  // 稀疏下落粒子：每条轨道固定种子，不做逐帧随机。
  float specks = 0.0;
  for (int i = 0; i < 12; i++) {
    float fi = float(i);
    float phase = hash(fi + 3.0) * 6.2831853;
    float orbit = 0.16 + hash(fi + 11.0) * 0.34;
    float ang = phase + uTime * (0.25 + hash(fi + 19.0) * 0.5);
    vec2 c = vec2(cos(ang), sin(ang) * 0.42) * orbit;
    float d = length(p - c);
    specks += (1.0 - smoothstep(0.0, 0.008 + hash(fi + 27.0) * 0.006, d))
            * (0.4 + 0.6 * hash(fi + 31.0));
  }

  vec3 base = vec3(0.043, 0.059, 0.078);
  vec3 col = base
           + uAccent * (ring * 0.55 + rim * 0.35) * uIntensity
           + vec3(0.85, 0.89, 1.0) * specks * 0.55 * uIntensity;
  col *= 1.0 - hole * 0.9;
  fragColor = vec4(col, 1.0);
}
