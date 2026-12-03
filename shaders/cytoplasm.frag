#version 320 es

// 阶段 6 · G2 流体背景 shader（S1 视口背景层的可选实现）。
// 风格：荧光显微矢量图谱的「细胞质」质感 —— 低饱和、缓慢流动、细颗粒。
// 与 stage 6 之前的静态 RadialGradient + 格栅并存，由 P5 开关决定启用。

#include <flutter/runtime_effect.glsl>

precision mediump float;

uniform vec2 uSize;
uniform float uTime;
uniform vec3 uAccent;

out vec4 fragColor;

// 不用 value noise：全屏每像素 3 次 hash 噪声（≈12 次 sin）在 1264x681 上
// 实测把真实主界面从 15.7ms 推到 19.05ms。改为三层低频正弦波叠加，
// 每像素 3 次 sin，观感仍是缓慢流动的细胞质，成本降一个数量级。
void main() {
  vec2 px = FlutterFragCoord().xy;
  vec2 uv = px / max(uSize, vec2(1.0));

  float t = uTime * 0.35;
  float w1 = sin(uv.x * 7.0 + uv.y * 4.0 + t);
  float w2 = sin(uv.x * -5.0 + uv.y * 9.0 - t * 0.8);
  float w3 = sin((uv.x + uv.y) * 13.0 + t * 0.5);
  float flow = 0.5 + 0.25 * w1 + 0.15 * w2 + 0.10 * w3;

  // 中心稍亮、边缘沉入深色底；与 theme.json 的 #0B0F14 基调一致。
  float vignette = 1.0 - smoothstep(0.25, 0.95, length(uv - vec2(0.5, 0.42)));
  float body = flow * (0.35 + 0.65 * vignette);

  // 细格栅（每 32px 一根）以极低透明度保留「科研观测台」的读数感。
  vec2 g = abs(fract(px / 32.0) - 0.5);
  float grid = (1.0 - smoothstep(0.46, 0.5, max(g.x, g.y))) * 0.018;

  vec3 base = vec3(0.043, 0.059, 0.078);
  vec3 col = base + uAccent * body * 0.11 + vec3(grid);
  fragColor = vec4(col, 1.0);
}
