import 'dart:convert';
import 'dart:io';

import 'package:cellsim/persistence/save_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sim_core/sim_core.dart';

/// U6：存档往返 —— 导出 → 重置 → 导入 → 数值一致；以及 F9 的损坏回退。
void main() {
  late Directory tmp;
  late SaveStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cellsim_save_test');
    store = SaveStore(tmp); // 直接注入目录，绕过 path_provider
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  SaveV1 sample() => SaveV1(
    protoplasm: 1234.5,
    symbol: 42,
    core: 7,
    prestigeCount: 2,
    eraIndex: 6,
    generatorCounts: <String, int>{'g.seep': 12, 'g.coccus': 3},
    unlockedNodeIds: <String>{'n.membrane', 'n.amphibian'},
    achievementIds: <String>{'a.first_buy'},
    lastSeenEpochMs: 1700000000000,
    reducedMotion: true,
    colorBlindMode: true,
    onboardingDone: true,
  );

  test('无存档时返回空且不算 recovered', () {
    final LoadResult r = store.load();
    expect(r.save, isNull);
    expect(r.recovered, isFalse);
  });

  test('写入后能原样读回（U6 往返）', () {
    expect(store.save(sample()), isTrue);
    final LoadResult r = store.load();
    expect(r.save, isNotNull);
    expect(r.recovered, isFalse);

    final SaveV1 s = r.save!;
    expect(s.protoplasm, closeTo(1234.5, 1e-9));
    expect(s.symbol, closeTo(42, 1e-9));
    expect(s.core, closeTo(7, 1e-9));
    expect(s.eraIndex, 6);
    expect(s.countOf('g.seep'), 12);
    expect(s.unlockedNodeIds, contains('n.membrane'));
    expect(s.achievementIds, contains('a.first_buy'));
    expect(s.reducedMotion, isTrue);
    expect(s.colorBlindMode, isTrue);
    expect(s.onboardingDone, isTrue);
    expect(s.lastSeenEpochMs, 1700000000000);
  });

  test('导出文本 → 清空 → 导入，数值一致（U6 完整链条）', () {
    final SaveV1 before = sample();
    final String exported = store.exportText(before);
    expect(store.save(before), isTrue);

    store.clear();
    expect(store.load().save, isNull, reason: 'clear 后应无存档');

    final SaveV1 imported = store.importText(exported);
    expect(store.save(imported), isTrue);

    final SaveV1 after = store.load().save!;
    expect(after.protoplasm, closeTo(before.protoplasm, 1e-9));
    expect(after.eraIndex, before.eraIndex);
    expect(after.generatorCounts, before.generatorCounts);
    expect(after.unlockedNodeIds, before.unlockedNodeIds);
  });

  test('主档损坏时回退到 .bak 并标记 recovered（F9）', () {
    expect(store.save(sample()), isTrue); // 写第一份 → 无 bak
    final SaveV1 second = sample()..protoplasm = 999999;
    expect(store.save(second), isTrue); // 写第二份 → 旧档变 bak

    // 人为写坏主档
    File('${tmp.path}${Platform.pathSeparator}save_v1.json')
        .writeAsStringSync('{ 这不是 JSON');

    final LoadResult r = store.load();
    expect(r.recovered, isTrue);
    expect(r.error, contains('回退'));
    expect(r.save, isNotNull);
    expect(
      r.save!.protoplasm,
      closeTo(1234.5, 1e-9),
      reason: '应读回第一份（bak）而不是损坏的第二份',
    );
  });

  test('主档与备份都坏时返回空档并标记 recovered，且不删文件', () {
    expect(store.save(sample()), isTrue);
    expect(store.save(sample()), isTrue);

    File('${tmp.path}${Platform.pathSeparator}save_v1.json')
        .writeAsStringSync('broken');
    File('${tmp.path}${Platform.pathSeparator}save_v1.json.bak')
        .writeAsStringSync('broken');

    final LoadResult r = store.load();
    expect(r.recovered, isTrue);
    expect(r.save, isNull);
    expect(
      File('${tmp.path}${Platform.pathSeparator}save_v1.json').existsSync(),
      isTrue,
      reason: '不得静默删除玩家文件',
    );
  });

  test('导入非法文本抛 ContentException', () {
    expect(() => store.importText('not json'), throwsA(isA<FormatException>()));
    expect(
      () => store.importText(jsonEncode(<String, int>{'a': 1})),
      throwsA(
        isA<ContentException>().having(
          (ContentException e) => e.message,
          'message',
          contains('schemaVersion'),
        ),
      ),
    );
  });

  test('写入后不残留 .tmp', () {
    store.save(sample());
    expect(
      File('${tmp.path}${Platform.pathSeparator}save_v1.json.tmp').existsSync(),
      isFalse,
    );
  });
}
