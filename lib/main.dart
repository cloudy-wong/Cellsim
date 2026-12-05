/// 应用入口：读主题与内容 → 载存档 → 结算离线 → 跑 S1。
///
/// 两条编译期开关，只为把验收变成可自动化的产物：
///   --dart-define=SHOT_PATH=<绝对路径>   首帧后自动截图并退出
///   --dart-define=SHOT_SIZE=420x780      以指定逻辑尺寸渲染（三断点取证，U3）
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/scheduler.dart' show FrameTiming, SchedulerBinding;
import 'package:flutter/services.dart'
    show rootBundle, SystemChrome, SystemUiMode, SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:sim_core/sim_core.dart';

import 'data/content_i18n.dart';
import 'l10n/l10n.dart';
import 'painting/effect_shaders.dart';
import 'persistence/save_store.dart';
import 'theme/tokens.dart';
import 'ui/achievements_screen.dart';
import 'ui/archive_screen.dart';
import 'ui/intro_screen.dart';
import 'ui/perf_scroll.dart';
import 'ui/portrait_sheet.dart';
import 'data/logs.dart';
import 'ui/logs_screen.dart';
import 'ui/sim_screen.dart';
import 'ui/tree_screen.dart';

const String _shotPath = String.fromEnvironment('SHOT_PATH');
const String _shotSize = String.fromEnvironment('SHOT_SIZE');
const String _shotScreen = String.fromEnvironment('SHOT_SCREEN');
const String _shotFlags = String.fromEnvironment('SHOT_FLAGS');

/// Output directory for `SHOT_SCREEN=sheet:*` captures.
const String _shotDir = String.fromEnvironment('SHOT_DIR');

/// 阶段 6 · 十时代截图：`SHOT_FLAGS=era:N` 覆盖示例存档的时代（1–10）。
/// 只改截图用的演示存档，不动真实存档与任何内容行（M7）。
final int? _shotEra = _parseShotEra(_shotFlags);

int? _parseShotEra(String flags) {
  // v1.13.2：允许多个 flag 并存（"deep era:9"）。原先只认「整串以 era: 开头」，
  // 和别的 flag 一起写就被静默忽略 —— 取证时踩过一次（谱系拍到空页）。
  for (final String token in flags.split(RegExp(r'[\s,]+'))) {
    if (!token.startsWith('era:')) continue;
    final int? e = int.tryParse(token.substring(4));
    if (e == null) continue;
    return e < 1 ? 1 : (e > 10 ? 10 : e);
  }
  return null;
}

/// U8 性能采集开关：120 张渐变肖像卡连续滚动 10 秒，打印平均帧时间后自退。
///
/// 用字符串比较而不是 `bool.fromEnvironment`：后者只认 "true"，
/// 传 `PERF_SCROLL=1` 会静默变成 false（实测踩过一次，页面根本没打开）。
const String _perfFlag = String.fromEnvironment('PERF_SCROLL');
const bool _perfScroll = _perfFlag == 'true' || _perfFlag == '1';

/// U4 采集开关：直接跑真实主界面（S1），测它的帧时间。
///
/// 为什么必须测真实主界面而不只用独立探针：
/// 独立探针把图元排成等分网格、尺寸固定；真实视口里图元会漂移，
/// 绘制尺寸随位置变化 → Picture 缓存 key 里的 sizeQ 跟着变 → 缓存抖动。
/// 这两种负载的帧时间可能差一个量级，只有真实主界面说了算。
const String _perfViewportFlag = String.fromEnvironment('PERF_VIEWPORT');
const bool _perfViewport =
    _perfViewportFlag == 'true' || _perfViewportFlag == '1';

/// U4 采集的结果落盘路径。profile 模式下 stdout 不稳定回传，必须落盘。
const String _perfViewportOut = String.fromEnvironment('PERF_OUT');

/// 阶段 4 验收：满配进化树缩到最小时的帧时间。与 U4 共用采集宿主，
/// 但用 Ticker 每帧驱动树视图重绘（静止画面不会产生 FrameTiming）。
const String _perfTreeFlag = String.fromEnvironment('PERF_TREE');
const bool _perfTree = _perfTreeFlag == 'true' || _perfTreeFlag == '1';
const String _perfTreeOut = String.fromEnvironment('PERF_TREE_OUT');

/// 离线结算结果（S7）。
class OfflineReport {
  const OfflineReport({
    required this.elapsed,
    required this.cap,
    required this.protoplasm,
    required this.symbol,
  });

  final Duration elapsed;
  final Duration cap;
  final double protoplasm;
  final double symbol;

  bool get capped => elapsed > cap;
}

late Boot _baseBoot;

/// 切换语言：重新加载文案包与内容包，再整树重建。
/// 存档里的语言由设置面板负责写入，这里只负责生效。
Future<void> applyLocale(String locale) async {
  await LanguagePack.load(locale);
  Boot localized = _baseBoot;
  if (locale == 'en' && _baseBoot.content != null) {
    final LogBook logs = await LogBook.load();
    final LocalizedContent localizedContent =
        await ContentI18n.english(_baseBoot.content!, logs);
    localized = _baseBoot.copyWith(
      content: localizedContent.content,
      logBook: localizedContent.logs,
    );
  }
  runApp(
    CellsimApp(
      boot: localized,
      locale: locale,
      onLocaleChanged: applyLocale,
    ),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 内容让出系统栏（状态栏 / 手势条），而不是顶到屏幕边缘。
  // edgeToEdge：Android 15 起强制边到边，这里显式声明 + 亮色图标，
  // 让 HUD 与底部导航通过 SafeArea 自动避开状态栏和手势条（用户反馈「跨过状态栏」）。
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  // 阶段 6 · G2：shader 加载失败会静默降级到静态渐变，不阻塞首屏。
  await EffectShaders.preload();
  _baseBoot = await Boot.load();
  await applyLocale(_baseBoot.engine?.save.locale ?? 'zh');
}

class Boot {
  Boot({
    this.content,
    required this.tokens,
    this.error,
    this.engine,
    this.store,
    this.offline,
    this.recoveredMessage,
    this.isFirstRun = false,
    this.activeSlot = 1,
    this.rootStore,
    this.logBook,
  });

  final ContentBundle? content;
  final Tokens tokens;
  final String? error;
  final GameEngine? engine;
  final SaveStore? store;
  final OfflineReport? offline;
  final String? recoveredMessage;

  /// 真正的新存档（从未落盘过）才放开场动画。不进存档 schema，
  /// 也不复用 onboardingDone —— 那是 S8 两步引导的标记。
  final bool isFirstRun;

  /// v1.11：当前激活的存档槽位号与根目录 store（供存档管理 UI 用）。
  final int activeSlot;
  final SaveStore? rootStore;

  /// 已按当前语言本地化的观测日志（为空时由日志页自行读取）。
  final LogBook? logBook;

  bool get ok => content != null && engine != null && error == null;

  Boot copyWith({ContentBundle? content, LogBook? logBook}) => Boot(
        content: content ?? this.content,
        tokens: tokens,
        error: error,
        engine: engine,
        store: store,
        offline: offline,
        recoveredMessage: recoveredMessage,
        isFirstRun: isFirstRun,
        activeSlot: activeSlot,
        rootStore: rootStore,
        logBook: logBook ?? this.logBook,
      );

  static Future<Boot> load() async {
    Tokens tokens = Tokens.fallback;
    try {
      tokens = Tokens.parse(
        await rootBundle.loadString('assets/content/theme.json'),
      );
    } catch (_) {
      // 主题缺失不致命，用 fallback 保证不白屏
    }

    ContentBundle content;
    try {
      content = ContentBundle.parse(
        erasSource: await rootBundle.loadString('assets/content/eras.json'),
        generatorsSource: await rootBundle.loadString(
          'assets/content/generators.json',
        ),
        nodesSource: await rootBundle.loadString('assets/content/nodes.json'),
        achievementsSource: await rootBundle.loadString(
          'assets/content/achievements.json',
        ),
      );
      final List<ContentException> errors = content.validate();
      if (errors.isNotEmpty) {
        return Boot(tokens: tokens, error: errors.first.toString());
      }
    } on ContentException catch (e) {
      return Boot(tokens: tokens, error: e.toString());
    } on FlutterError catch (e) {
      return Boot(tokens: tokens, error: e.message);
    }

    // 截图/取证模式：不读盘、不结算离线，直接用示例进度，保证产物可复现。
    // SHOT_FLAGS 单独出现时也走示例进度（真机取证需要，但不想让截图宿主 2.6s 自退）。
    if (_shotPath.isNotEmpty || _shotFlags.isNotEmpty) {
      return Boot(
        content: content,
        tokens: tokens,
        engine: GameEngine(content: content, save: _demoSave(content)),
      );
    }

    SaveStore? store;
    SaveStore? root;
    LoadResult? loaded;
    int activeSlot = 1;
    try {
      root = SaveStore.openSync();
      if (root != null) {
        // v1.11：把老单档迁移到 slot_1，之后都按槽位读写。
        SaveStore.migrateLegacy(root);
        activeSlot = SaveStore.activeSlot(root);
        // 激活槽不存在时回退到已有槽或新建。
        List<int> slots = SaveStore.listSlots(root);
        if (!slots.contains(activeSlot)) {
          activeSlot = slots.isEmpty ? SaveStore.createSlot(root) : slots.first;
          SaveStore.setActiveSlot(root, activeSlot);
        }
        store = SaveStore.forSlot(root, activeSlot);
        loaded = store.load();
      }
    } catch (_) {
      // 无法定位可写目录时退化为「不落盘」，游戏仍可玩
      store = null;
    }

    // 内容表里已删除的生成器可能仍留在老存档的培养皿坐标里。这类孤儿条目
    // 会继续参与协同连线的绘制（经济侧也按坐标配对），所以读档时统一清掉；
    // 只动 placed，生成器数量与货币一律不碰。
    final SaveV1 save = loaded?.save ?? SaveV1();
    save.placed.removeWhere(
      (String id, List<double> _) => content.generator(id) == null,
    );

    final GameEngine engine = GameEngine(
      content: content,
      save: save,
    );
    // stampNow 会把 lastSeenEpochMs 写成当前时间，所以必须在此刻判断"新存档"。
    final bool isFirstRun =
        loaded?.save == null || (loaded?.save?.lastSeenEpochMs ?? 0) == 0;

    OfflineReport? offline;
    final int now = DateTime.now().millisecondsSinceEpoch;
    final int last = loaded?.save?.lastSeenEpochMs ?? 0;
    if (last > 0 && now > last) {
      final Duration elapsed = Duration(milliseconds: now - last);
      if (elapsed.inSeconds > 60) {
        final double p0 = engine.save.protoplasm;
        final double s0 = engine.save.symbol;
        engine.advance(elapsed);
        offline = OfflineReport(
          elapsed: elapsed,
          cap: const Duration(hours: 8),
          protoplasm: engine.save.protoplasm - p0,
          symbol: engine.save.symbol - s0,
        );
      }
    }
    engine.stampNow(now);

    return Boot(
      content: content,
      tokens: tokens,
      engine: engine,
      store: store,
      offline: offline,
      recoveredMessage: loaded != null && loaded.recovered
          ? loaded.error
          : null,
      isFirstRun: isFirstRun,
      activeSlot: activeSlot,
      rootStore: root,
    );
  }

  /// 截图用示例进度：多个生成器、非零数值、时代 4。
  ///
  /// `SHOT_FLAGS=advance` 时改为「第 1 时代节点全部解锁」，用来取证 S1 的「推进 →」按钮
  /// （该按钮只在 eraComplete 时出现，正常示例进度看不到）。
  ///
  /// `SHOT_FLAGS=poor` 时改为「时代 1 + 余额 8 + 只有一个最便宜的生成器」，
  /// 用来取证 F2 的「还需 N · 预计 Ns 后可购买」提示（正常示例余额买得起，看不到这一行）。
  ///
  /// 为什么必须是时代 1：时代 4 的产出是 587M/s，截图在 2.6 秒后才拍，
  /// 余额早就被自动收入冲回几亿，那一行「买不起」的提示根本不会出现。
  /// 时代 1 的最便宜生成器只要 12、产出 0.86/s，余额 8 时缺口 4、约 5 秒后可买。
  /// `SHOT_FLAGS=chain` 时改为「时代 4 + 前三个时代节点全部解锁」，
  /// 专门给 S2 单链伪 3D 取证用：只有 4 个已观测节点时链子太短，截图读不出"链条"。
  static SaveV1 _demoSave(ContentBundle content) {
    if (_shotFlags.contains('advance')) {
      final Set<String> era1 = <String>{
        for (final Node n in content.nodes)
          if (n.era == 1 && n.line == ContentLine.bio) n.id,
      };
      return SaveV1(
        protoplasm: 4.2e6,
        eraIndex: 1,
        generatorCounts: <String, int>{'g.seep': 24, 'g.vesicle': 9},
        unlockedNodeIds: era1,
        onboardingDone: true,
      );
    }
    if (_shotFlags.contains('chain')) {
      final Set<String> early = <String>{
        for (final Node n in content.nodes)
          if (n.era <= 3 && n.line == ContentLine.bio) n.id,
      };
      return SaveV1(
        protoplasm: 9.9e7,
        symbol: 0,
        eraIndex: 4,
        generatorCounts: <String, int>{'g.seep': 18, 'g.coccus': 12},
        unlockedNodeIds: early,
        onboardingDone: true,
      );
    }
    // v1.13.2 取证：`SHOT_FLAGS=deep` 造「时代 4 + 时代 1–4 节点全部解锁」，
    // 用来给谱系分页（每页一个时代）出图 —— 分页后只看「已观测」，
    // 当前时代没有已观测节点时整页是空的。
    if (_shotFlags.contains('deep')) {
      return SaveV1(
        protoplasm: 9.9e7,
        symbol: 64,
        eraIndex: _shotEra ?? 4,
        generatorCounts: <String, int>{'g.seep': 18, 'g.coccus': 12},
        unlockedNodeIds: <String>{
          for (final Node n in content.nodes)
            if (n.era <= (_shotEra ?? 4)) n.id,
        },
        onboardingDone: true,
      );
    }
    // v1.13.3 取证：`SHOT_FLAGS=empty` 造「全新存档」——培养皿必须是空的，
    // 屏幕上只有「点击视野收割原生质」这一步引导。
    if (_shotFlags.contains('empty')) {
      return SaveV1(onboardingDone: false);
    }
    if (_shotFlags.contains('poor')) {
      return SaveV1(
        protoplasm: 8.0,
        symbol: 0,
        eraIndex: 1,
        generatorCounts: <String, int>{'g.seep': 1},
        unlockedNodeIds: <String>{'n.membrane'},
        onboardingDone: true,
      );
    }
    // v1.13.2 取证：`SHOT_FLAGS=many` 造一份「已解锁 16 个物种」的进度，
    // 专门用来看培养皿格子被压小之后的效果（格子加大加宽改了这里）。
    if (_shotFlags.contains('many')) {
      final List<Generator> pool = <Generator>[
        for (final Generator g in content.generators)
          if (g.era <= 4 && g.line == ContentLine.bio) g,
      ].take(16).toList();
      return SaveV1(
        protoplasm: 9.2e7,
        symbol: 0,
        eraIndex: 4,
        generatorCounts: <String, int>{
          for (int i = 0; i < pool.length; i++) pool[i].id: 24 - i,
        },
        unlockedNodeIds: <String>{
          for (final Node n in content.nodes)
            if (n.era <= 4) n.id,
        },
        onboardingDone: true,
      );
    }
    return SaveV1(
      reducedMotion: _shotFlags.contains('reduced'),
      colorBlindMode: _shotFlags.contains('cb'),
      protoplasm: 8.4e6,
      symbol: 128,
      eraIndex: _shotEra ?? 4,
      generatorCounts: <String, int>{
        'g.seep': 18,
        'g.coccus': 12,
        'g.colony': 7,
        'g.jelly': 3,
      },
      unlockedNodeIds: <String>{
        'n.membrane',
        'n.nucleus',
        'n.adhesion',
        'n.gill',
      },
      // 截图用的成就样例：前两个时代部分达成，成就页两态都能看到
      achievementIds: <String>{
        'a.first_buy',
        'a.click100',
        'a.membrane',
        'a.ribozyme',
        'a.gradient',
        'a.nucleus',
        'a.mito',
        'a.photo',
      },
      onboardingDone: true,
      // 截图用的培养皿样例：三个物种彼此相邻（3 对 → 协同 ×1.18），另有一个孤立的
      placed: <String, List<double>>{
        'g.seep': <double>[0.32, 0.40],
        'g.coccus': <double>[0.44, 0.34],
        'g.colony': <double>[0.38, 0.54],
        'g.jelly': <double>[0.78, 0.72],
      },
    );
  }
}

/// 应用级本地化委托。必须包含 [GlobalMaterialLocalizations]：
/// `MaterialApp` 一旦显式设 `locale: zh`，缺了它 `MaterialLocalizations.of`
/// 会返回 null，任何 `showDialog`（离线结算、设置、确认框）都会抛 null check。
const List<LocalizationsDelegate<dynamic>> kAppLocalizationsDelegates =
    GlobalMaterialLocalizations.delegates;

class CellsimApp extends StatelessWidget {
  const CellsimApp({
    super.key,
    required this.boot,
    this.locale = 'zh',
    this.onLocaleChanged,
  });

  final Boot boot;
  final String locale;
  final ValueChanged<String>? onLocaleChanged;

  @override
  Widget build(BuildContext context) {
    final Tokens t = boot.tokens;
    Widget home = boot.ok
        ? _home(t, onLocaleChanged)
        : BootError(message: boot.error ?? tr('未知错误'), tokens: t);

    final Size? forced = _parseSize(_shotSize);
    if (forced != null) home = _FixedCanvas(size: forced, child: home);

    final Widget app = MaterialApp(
      key: ValueKey<String>(locale),
      title: tr('Cellsim：显微纪元'),
      locale: ui.Locale(locale),
      supportedLocales: const <ui.Locale>[
        ui.Locale('zh'),
        ui.Locale('en'),
      ],
      localizationsDelegates: kAppLocalizationsDelegates,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: t.bg,
        canvasColor: t.bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: t.protoplasm,
          brightness: Brightness.dark,
          surface: t.surface,
        ),
        fontFamily: null, // 系统字体，不引自定义字体
      ),
      home: home,
    );

    if (_shotPath.isEmpty) return app;
    return _ShotHost(path: _shotPath, child: app);
  }

  /// 决定首屏。默认是 S1；验收用的三条通路（tree / achv / portrait:<form>）
  /// 与性能采集（PERF_SCROLL）都走编译期开关，正式运行不受影响。
  Widget _home(Tokens t, ValueChanged<String>? onLocaleChanged) {
    if (_perfScroll) {
      return PerfScrollScreen(content: boot.content!, tokens: t);
    }
    if (_perfTree) {
      return _PerfViewportHost(
        screenLabel:
            'tree (S2 进化树，满配 ${boot.content!.nodes.length} 节点，scale=0.35)',
        outPath: _perfTreeOut,
        child: TreeScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
          initialScale: 0.35,
          perfDrive: true,
        ),
      );
    }
    if (_perfViewport) {
      return _PerfViewportHost(
        outPath: _perfViewportOut,
        child: SimScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
          store: boot.store,
          offline: boot.offline,
          recoveredMessage: boot.recoveredMessage,
          onLocaleChanged: onLocaleChanged,
        ),
      );
    }
    // §7 前置：identity 剪影取证页。`sheet:batch` 出全部、`sheet:all` 出 12 族代表、
    // sheet:batch = all, sheet:all = representatives, sheet:<form> = one form.
    if (_shotScreen.startsWith('sheet:')) {
      final String raw = _shotScreen.substring('sheet:'.length);
      return _IdentitySheetHost(
        dir: _shotDir.isEmpty ? 'docs/identity' : _shotDir,
        only: raw == 'batch' ? '' : raw,
        content: boot.content!,
        tokens: t,
      );
    }
    if (_shotScreen.startsWith('portrait:')) {
      final String raw = _shotScreen.substring('portrait:'.length);
      for (final PortraitForm f in PortraitForm.values) {
        if (f.name == raw) {
          return PortraitSheet(content: boot.content!, tokens: t, form: f);
        }
      }
    }
    switch (_shotScreen) {
      case 'tree':
        return TreeScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
        );
      case 'settings':
        return SimScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
          store: boot.store,
          autoOpenSettings: true,
          onLocaleChanged: onLocaleChanged,
        );
      // v1.13.3 取证：开场层单独出图（`SHOT_SCREEN=intro`）。安卓上出现过
      // 「开场一直黑屏、按钮点不到」，这一页用来核对文案与「轻触任意处」提示。
      case 'intro':
        return IntroOverlay(tokens: t, reducedMotion: false, onDone: () {});
      case 'archive':
        return ArchiveScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
        );
      case 'logs':
        return _LogsRoute(
          tokens: t,
          engine: boot.engine!,
          eras: boot.content!.eras,
          logBook: boot.logBook,
        );
      case 'achv':
        return AchievementsScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
        );
      default:
        final Widget game = SimScreen(
          content: boot.content!,
          tokens: t,
          engine: boot.engine!,
          store: boot.store,
          offline: boot.offline,
          recoveredMessage: boot.recoveredMessage,
          rootStore: boot.rootStore,
          activeSlot: boot.activeSlot,
          onLocaleChanged: onLocaleChanged,
        );
        // 开局动画只挡真正的新存档；截图/性能通路走上面的分支，不受影响。
        if (!boot.isFirstRun) return game;
        return IntroGate(
          tokens: t,
          firstRun: true,
          reducedMotion: boot.engine!.save.reducedMotion,
          child: game,
        );
    }
  }

  static Size? _parseSize(String raw) {
    if (raw.isEmpty) return null;
    final List<String> parts = raw.split('x');
    if (parts.length != 2) return null;
    final double? w = double.tryParse(parts[0]);
    final double? h = double.tryParse(parts[1]);
    if (w == null || h == null) return null;
    return Size(w, h);
  }
}

/// 把界面按指定逻辑尺寸渲染，用于三断点取证（U3）。
class _FixedCanvas extends StatelessWidget {
  const _FixedCanvas({required this.size, required this.child});

  final Size size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: const Color(0xFF000000),
      child: Center(
        child: Container(
          width: size.width,
          height: size.height,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFF2A3742)),
          ),
          child: MediaQuery(
            data: MediaQueryData(
              size: size,
              devicePixelRatio: 1,
              padding: EdgeInsets.zero,
              textScaler: TextScaler.noScaling,
            ),
            child: ClipRect(child: child),
          ),
        ),
      ),
    );
  }
}

/// identity 剪影页的宿主：首帧后批量渲染、落盘、打印结果并退出。
///
/// 与 [_ShotHost] 分开是因为它的产物不止一张 PNG：每页还带一份几何清单
/// （`<name>.json`）与盲测答案表（`<name>-answers.json`），由审计脚本消费。
class _IdentitySheetHost extends StatefulWidget {
  const _IdentitySheetHost({
    required this.dir,
    required this.only,
    required this.content,
    required this.tokens,
  });

  final String dir;
  final String only;
  final ContentBundle content;
  final Tokens tokens;

  @override
  State<_IdentitySheetHost> createState() => _IdentitySheetHostState();
}

class _IdentitySheetHostState extends State<_IdentitySheetHost> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    try {
      final int pages = await IdentitySheets.render(
        content: widget.content,
        tokens: widget.tokens,
        dir: widget.dir,
        only: widget.only,
      );
      stdout.writeln('SHEET_DONE pages=$pages dir=${widget.dir}');
      exit(0);
    } catch (e) {
      stdout.writeln('SHEET_FAILED $e');
      exit(4);
    }
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Color(0xFF0B0F14));
}

/// 截图宿主：首帧稳定后把整棵渲染树烤成 PNG 并退出进程。
class _ShotHost extends StatefulWidget {
  const _ShotHost({required this.path, required this.child});

  final String path;
  final Widget child;

  @override
  State<_ShotHost> createState() => _ShotHostState();
}

class _ShotHostState extends State<_ShotHost> {
  final GlobalKey _key = GlobalKey();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 2600), _capture);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _capture() async {
    try {
      final RenderRepaintBoundary boundary =
          _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final ui.Image image = await boundary.toImage(pixelRatio: 1.0);
      final ByteData? data = await image.toByteData(
        format: ui.ImageByteFormat.png,
      );
      if (data == null) {
        stdout.writeln('SHOT_FAILED: toByteData 返回 null');
        exit(3);
      }
      final File f = File(widget.path);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(data.buffer.asUint8List());
      stdout.writeln(
        'SHOT_SAVED ${f.absolute.path} '
        '${image.width}x${image.height} ${data.lengthInBytes}B',
      );
      exit(0);
    } catch (e) {
      stdout.writeln('SHOT_FAILED: $e');
      exit(4);
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(key: _key, child: widget.child);
  }
}

/// 日志页需要先异步读 asset，这里做个极小的装载壳（仅验收通路使用）。
class _LogsRoute extends StatelessWidget {
  const _LogsRoute({
    required this.tokens,
    required this.engine,
    required this.eras,
    this.logBook,
  });

  final Tokens tokens;
  final GameEngine engine;
  final List<Era> eras;
  final LogBook? logBook;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LogBook>(
      future: logBook != null ? Future<LogBook>.value(logBook) : LogBook.load(),
      builder: (BuildContext context, AsyncSnapshot<LogBook> snap) {
        if (!snap.hasData) {
          return Scaffold(backgroundColor: tokens.bg, body: const SizedBox());
        }
        return LogsScreen(
          tokens: tokens,
          engine: engine,
          book: snap.data!,
          eras: eras,
        );
      },
    );
  }
}

class BootError extends StatelessWidget {
  const BootError({super.key, required this.message, required this.tokens});

  final String message;
  final Tokens tokens;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: tokens.bg,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                tr('内容加载失败'),
                style: tokens.styles['headline']!.copyWith(
                  color: tokens.danger,
                ),
              ),
              const SizedBox(height: 12),
              SelectableText(
                message,
                style: tokens.styles['body']!.copyWith(
                  color: tokens.textSecondary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                tr('修好后执行：dart run tools/validate_content.dart'),
                style: tokens.styles['label']!.copyWith(
                  color: tokens.textDisabled,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// U4 帧时间采集宿主：包住真实主界面，采样它的帧时间。
///
/// 只在 `--dart-define=PERF_VIEWPORT=1` 时挂上，正式运行不受影响。
///
/// 采集口径与独立探针一致：
///   - 丢掉开头若干帧当预热（首帧要建 Picture、编译着色器）
///   - 用 FrameTiming.totalSpan 作为帧时间
///   - 到点无条件出结果并退出（不等帧数，避免 timings 不送货时永远不出结果）
class _PerfViewportHost extends StatefulWidget {
  const _PerfViewportHost({
    required this.child,
    required this.outPath,
    this.screenLabel = 'sim (S1 主界面，真实视口)',
  });

  final Widget child;
  final String outPath;
  final String screenLabel;

  @override
  State<_PerfViewportHost> createState() => _PerfViewportHostState();
}

class _PerfViewportHostState extends State<_PerfViewportHost> {
  /// 预热帧数。首帧要建 Picture、编译着色器，冷帧不代表稳态。
  static const int _warmup = 90;

  final List<double> _frameMs = <double>[];
  Timer? _deadline;
  bool _reported = false;

  @override
  void initState() {
    super.initState();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _deadline = Timer(const Duration(seconds: 30), () {
      if (_reported) return;
      _reported = true;
      _report();
    });
  }

  @override
  void dispose() {
    _deadline?.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    super.dispose();
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final FrameTiming ft in timings) {
      _frameMs.add(ft.totalSpan.inMicroseconds / 1000.0);
    }
  }

  void _report() {
    final List<double> used = _frameMs.length > _warmup
        ? (_frameMs.skip(_warmup).toList()..sort())
        : <double>[];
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
      '=== PERF_VIEWPORT_RESULT ===',
      'screen       : ${widget.screenLabel}',
      'frames_total : ${_frameMs.length}',
      'frames_used  : ${used.length} (warmup $_warmup dropped)',
      'avg_ms       : ${avg.toStringAsFixed(2)}',
      'p95_ms       : ${p95.toStringAsFixed(2)}',
      'p99_ms       : ${p99.toStringAsFixed(2)}',
      'fps_from_avg : ${avg > 0 ? (1000 / avg).toStringAsFixed(1) : 'n/a'}',
      'verdict_16ms : ${used.isEmpty ? 'NO_TIMINGS' : (avg <= 16.0 ? 'PASS' : 'FAIL')}',
      '=== END ===',
    ];
    final String text = lines.join('\n');
    stdout.writeln(text);
    if (widget.outPath.isNotEmpty) {
      try {
        final File f = File(widget.outPath);
        f.parent.createSync(recursive: true);
        f.writeAsStringSync('$text\n');
      } catch (e) {
        stdout.writeln('PERF_OUT 写入失败: $e');
      }
    }
    stdout.flush();
    Timer(
      const Duration(milliseconds: 300),
      () => exit(used.isEmpty ? 2 : (avg <= 16.0 ? 0 : 1)),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
