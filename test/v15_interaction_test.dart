// 文件路径: test/v15_interaction_test.dart
// 用途: v1.5 五项玩家反馈的可机械核对部分：
//   1) 谱系节点不再是死物（物理积分会改变世界坐标）
//   2) 放大让节点散开（弹簧自然长度随 zoom 增长）
//   3) 拖拽节点会带动邻居（力通过弹簧传导）
//   4) compact 断点（手机）买得起时能看到直连谱系的入口
//   5) 新存档放开场介绍，点「开始观测」即关闭

import 'dart:io';
import 'dart:math' as math;

import 'package:cellsim/theme/tokens.dart';
import 'package:cellsim/ui/intro_screen.dart';
import 'package:cellsim/ui/sim_screen.dart';
import 'package:cellsim/ui/tree_screen.dart';
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart' hide Curves;

ContentBundle _loadContent() => ContentBundle.parse(
  erasSource: File('assets/content/eras.json').readAsStringSync(),
  generatorsSource: File('assets/content/generators.json').readAsStringSync(),
  nodesSource: File('assets/content/nodes.json').readAsStringSync(),
  achievementsSource:
      File('assets/content/achievements.json').readAsStringSync(),
);

GameEngine _treeEngine(ContentBundle content) {
  final Set<String> early = <String>{
    for (final Node n in content.nodes.where((Node n) => n.era == 1).take(6))
      n.id,
  };
  return GameEngine(
    content: content,
    save: SaveV1(
      eraIndex: 1,
      protoplasm: 1e6,
      unlockedNodeIds: early,
      onboardingDone: true,
    ),
  );
}

Future<void> _teardown(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('谱系节点不是死物：物理积分让坐标随帧变化', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? snapshot;
    int ticks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _treeEngine(content),
          onPhysicsSample: (Map<String, Offset> m, Offset p, double z, String? drag) {
            snapshot = m;
            ticks++;
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(ticks, greaterThan(0), reason: 'Ticker 必须真的在跑，实测 ticks=$ticks');
    final Map<String, Offset> before = Map<String, Offset>.of(snapshot!);
    expect(before.length, 6, reason: '六个已观测节点应全部进入物理系统');

    // widget test 的 pump(Duration) 只走一帧；逐帧推进 60 帧才等于真实 1 秒
    for (int i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final Map<String, Offset> after = snapshot!;
    int moved = 0;
    for (final String id in before.keys) {
      if ((after[id]! - before[id]!).distance > 0.5) moved++;
    }
    expect(moved, greaterThan(0),
        reason: '漂移力+斥力+弹簧必须让至少一颗细胞动起来，不能是静态图');
    await _teardown(tester);
  });

  testWidgets('放大让节点散开：滚轮放大后相邻间距变大', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? snapshot;
    double zoomNow = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _treeEngine(content),
          onPhysicsSample: (Map<String, Offset> m, Offset p, double z, String? _) {
            snapshot = m;
            zoomNow = z;
          },
        ),
      ),
    );
    for (int i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final Map<String, Offset> ids = Map<String, Offset>.of(snapshot!);
    final String a = ids.keys.first;
    final String b = ids.keys.elementAt(1);
    final double d0 = (ids[a]! - ids[b]!).distance;
    // v1.13：树形布局的初始 fit 会先把 zoom 压到 <1，因此这里比的是
    // 「滚轮相对起始值放大了多少」，而不是一个绝对值。
    final double zoom0 = zoomNow;

    // 连续滚轮放大，等平滑缩放收敛
    for (int i = 0; i < 12; i++) {
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(0, -120),
        ),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
    for (int i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final double d1 = (snapshot![a]! - snapshot![b]!).distance;
    expect(zoomNow, greaterThan(zoom0 * 1.5),
        reason: '滚轮应让 zoom 明显放大，实测 $zoom0 → $zoomNow');
    expect(d1, greaterThan(d0 * 1.05),
        reason: '放大应让弹簧自然长度增长（zoom=$zoomNow），实测 $d0 → $d1');
    await _teardown(tester);
  });

  testWidgets('拖拽节点会带动相邻节点', (WidgetTester tester) async {
    final ContentBundle content = _loadContent();
    Map<String, Offset>? snapshot;
    double zoomNow = 1;
    Offset panNow = Offset.zero;
    String? dragged;
    bool grabCalled = false;
    String? grabAttempt;
    await tester.pumpWidget(
      MaterialApp(
        home: TreeScreen(
          content: content,
          tokens: Tokens.fallback,
          engine: _treeEngine(content),
          onPhysicsSample: (Map<String, Offset> m, Offset p, double z, String? drag) {
            snapshot = m;
            panNow = p;
            zoomNow = z;
            dragged = drag;
          },
          onNodeGrabbed: (String? id) {
            grabCalled = true;
            grabAttempt = id;
          },
        ),
      ),
    );
    await tester.pump();
    final Map<String, Offset> anchor = Map<String, Offset>.of(snapshot!);
    for (int i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final Map<String, Offset> before = Map<String, Offset>.of(snapshot!);
    // anchor 仅用于确认节点已进入物理系统；屏幕坐标改用相机 pan/zoom 真值。
    expect(anchor.length, 6);
    // 相机初始 pan = 世界坐标均值，zoom = 1；画布中心从真实布局取（含顶栏偏移）。
    final Offset world = before.values.first;
    final Offset canvasCenter =
        tester.getCenter(find.byKey(TreeScreen.canvasKey));
    final Offset screen = canvasCenter + (world - panNow) * zoomNow;
    final String draggedIdExpected = before.keys.first;
    final String neighbor = before.keys
        .skip(1)
        .reduce((String x, String y) =>
            (before[x]! - world).distance < (before[y]! - world).distance
                ? x
                : y);
    // 上面选出的邻居不该就是被抓的那颗（取的是"次近"）
    expect(draggedIdExpected, isNotEmpty);

    final TestGesture gesture = await tester.startGesture(screen);
    // 真实手指第一帧只挪几像素；一次跳 110px 会让 onScaleStart 拿到跳后的焦点。
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(90, 0));
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(grabCalled, isTrue, reason: 'onScaleStart 必须触发');
    final double nearest = before.values
        .map((Offset w) => ((canvasCenter + (w - panNow) * zoomNow) - screen).distance)
        .reduce(math.min);
    expect(grabAttempt, isNotNull,
        reason: '指尖应命中细胞，grab=$grabAttempt，位置 $screen / 画布中心 $canvasCenter / 最近细胞 $nearest');
    expect(dragged, isNotNull,
        reason: '命中后必须进入拖拽态');
    await gesture.up();
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    final double moveDragged =
        (snapshot![draggedIdExpected]! - before[draggedIdExpected]!).distance;
    final double moveNeighbor =
        (snapshot![neighbor]! - before[neighbor]!).distance;
    expect(moveDragged, greaterThan(50),
        reason: '被抓的细胞必须跟着手指走，实测位移 $moveDragged');
    expect(moveNeighbor, greaterThan(0.5),
        reason: '弹簧必须把邻居带走，实测位移 $moveNeighbor');
    await _teardown(tester);
  });

  testWidgets('手机断点买得起时出现直连谱系的入口', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: SimScreen(
          content: _loadContent(),
          tokens: Tokens.fallback,
          engine: GameEngine(
            content: _loadContent(),
            save: SaveV1(
              eraIndex: 1,
              protoplasm: 100,
              onboardingDone: true,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('进谱系'), findsOneWidget,
        reason: '420dp 宽度下条件满足时必须出现谱系入口，不能只藏在底部导航');
    await _teardown(tester);
  });

  testWidgets('新存档播放开场介绍，点击开始观测后关闭', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: IntroGate(
          tokens: Tokens.fallback,
          firstRun: true,
          reducedMotion: true,
          child: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('显微纪元'), findsOneWidget);
    expect(find.text('观测档案 · 第 000 页'), findsOneWidget);
    expect(find.textContaining('原生质'), findsOneWidget);

    await tester.tap(find.text('开始观测'));
    await tester.pump();
    expect(find.text('显微纪元'), findsNothing,
        reason: '点开始观测必须真正关掉开场层');
    await _teardown(tester);
  });
}
