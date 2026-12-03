import 'package:sim_core/sim_core.dart';
import 'package:test/test.dart';

const String _eras = '{"index":1,"id":"e1","name":"原始汤","accent":"#3FBFA0"}\n'
    '{"index":2,"id":"e2","name":"单细胞","accent":"#46C2B0"}\n'
    '{"index":3,"id":"e3","name":"多细胞","accent":"#62C79A"}\n'
    '{"index":4,"id":"e4","name":"海洋","accent":"#3E9BD6"}\n'
    '{"index":5,"id":"e5","name":"登陆","accent":"#7FBF5A"}\n'
    '{"index":6,"id":"e6","name":"恐龙","accent":"#C9A24A"}\n'
    '{"index":7,"id":"e7","name":"哺乳","accent":"#C77FA0"}\n'
    '{"index":8,"id":"e8","name":"灵长","accent":"#9B8BD6"}';

const String _gens = '{"id":"g1","name":"渗口","era":1,"line":"bio","baseCost":10,'
    '"costGrowth":1.10,"baseOutput":1,"requires":[],'
    '"visual":{"form":"blob","palette":["#46C2B0","#1B242D"],"organs":[],"ornament":"none","size":1.0,"motion":"pulse"}}\n'
    '{"id":"g2","name":"记号","era":8,"line":"symbol","baseCost":5,'
    '"costGrowth":1.10,"baseOutput":0.1,"requires":[],'
    '"visual":{"form":"primate","palette":["#9B8BD6","#1B242D"],"organs":[],"ornament":"none","size":1.0,"motion":"swim"}}';

const String _nodes = '{"id":"n1","name":"膜","era":1,"line":"bio","cost":20,'
    '"effect":"multiplier:2","requires":[],'
    '"visual":{"form":"coccus","palette":["#3FBFA0","#131A21"],"organs":[],"ornament":"none","size":1.0,"motion":"pulse"}}\n'
    '{"id":"n2","name":"记号核","era":8,"line":"bio","cost":50,'
    '"effect":"symbolRate:1","requires":[],'
    '"visual":{"form":"primate","palette":["#9B8BD6","#131A21"],"organs":[],"ornament":"none","size":1.0,"motion":"swim"}}';

ContentBundle _content() => ContentBundle.parse(
      erasSource: _eras,
      generatorsSource: _gens,
      nodesSource: _nodes,
      achievementsSource:
          '{"id":"a1","name":"甲","condition":"era >= 1","nodes":["n1"],'
          '"visual":{"form":"coccus","palette":["#46C2B0","#131A21"],"organs":[],"ornament":"none","size":1.0,"motion":"pulse"}}',
    );

void main() {
  group('GameEngine 产出与时间步', () {
    test('初始无产出、余额为零', () {
      final GameEngine e = GameEngine(content: _content());
      expect(e.bioRatePerSecond, 0);
      expect(e.save.protoplasm, 0);
    });

    test('tick 按固定步长积分，结果与解析解一致', () {
      final ContentBundle c = _content();
      final GameEngine e = GameEngine(
        content: c,
        save: SaveV1(protoplasm: 100, generatorCounts: <String, int>{'g1': 10}),
      );
      // g1 baseOutput 1 × 10 个 × 倍率 1 = 10/s
      expect(e.bioRatePerSecond, closeTo(10, 1e-9));
      e.tick(1.0);
      expect(e.save.protoplasm, closeTo(110, 1e-6));
      e.tick(0.5);
      expect(e.save.protoplasm, closeTo(115, 1e-6));
    });

    test('不足一步的时间不会丢失（留到下次）', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(generatorCounts: <String, int>{'g1': 1}),
      );
      e.tick(0.01);
      expect(e.save.protoplasm, 0);
      e.tick(0.01);
      expect(e.save.protoplasm, 0);
      // 累计 0.05 = 恰好一步，此时才结算
      e.tick(0.03);
      expect(e.save.protoplasm, closeTo(1 * 0.05, 1e-9));
    });

    test('advance 受 cap 限制', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(generatorCounts: <String, int>{'g1': 1}),
      );
      e.advance(const Duration(hours: 100), cap: const Duration(hours: 8));
      expect(e.save.protoplasm, closeTo(8 * 3600, 1e-3));
    });

    test('离线 60s 与在线 60s 数值一致', () {
      GameEngine build() => GameEngine(
            content: _content(),
            save: SaveV1(generatorCounts: <String, int>{'g1': 3}),
          );
      final GameEngine online = build();
      for (int i = 0; i < 60 * 20; i++) {
        online.tick(1 / 20);
      }
      final GameEngine offline = build()..advance(const Duration(seconds: 60));
      expect(offline.save.protoplasm, closeTo(online.save.protoplasm, 1e-9));
    });
  });

  group('GameEngine 购买', () {
    test('买不起时返回 0 且不改状态', () {
      final GameEngine e = GameEngine(content: _content());
      final Generator g = _content().generator('g1')!;
      expect(e.canAffordGenerator(g), isFalse);
      expect(e.buyGenerator(g, 1), 0);
      expect(e.save.countOf('g1'), 0);
    });

    test('买成功后扣款并增加数量', () {
      final GameEngine e = GameEngine(content: _content(), save: SaveV1(protoplasm: 100));
      final Generator g = _content().generator('g1')!;
      expect(e.buyGenerator(g, 3), 3);
      expect(e.save.countOf('g1'), 3);
      expect(e.save.protoplasm, closeTo(100 - (10 + 11 + 12.1), 1e-6));
    });

    test('requires 未满足时不可见/不可买', () {
      final ContentBundle c = ContentBundle.parse(
        erasSource: _eras,
        generatorsSource: '${_gens.split('\n').first}\n'
            '{"id":"g3","name":"后续","era":1,"line":"bio","baseCost":1,'
            '"costGrowth":1.10,"baseOutput":1,"requires":["g1"],'
            '"visual":{"form":"blob","palette":["#46C2B0","#1B242D"],"organs":[],"ornament":"none","size":1.0,"motion":"pulse"}}',
        nodesSource: _nodes,
        achievementsSource:
            '{"id":"a1","name":"甲","condition":"era >= 1","nodes":[],'
            '"visual":{"form":"coccus","palette":["#46C2B0","#131A21"],"organs":[],"ornament":"none","size":1.0,"motion":"pulse"}}',
      );
      final GameEngine e = GameEngine(content: c, save: SaveV1(protoplasm: 1000));
      final Generator g3 = c.generator('g3')!;
      expect(e.isGeneratorUnlocked(g3), isFalse);
      expect(e.buyGenerator(g3, 1), 0);
      e.buyGenerator(c.generator('g1')!, 1);
      expect(e.isGeneratorUnlocked(g3), isTrue);
    });

    test('maxAffordableGenerator 与实际可买数一致', () {
      final GameEngine e = GameEngine(content: _content(), save: SaveV1(protoplasm: 200));
      final Generator g = _content().generator('g1')!;
      final int k = e.maxAffordableGenerator(g);
      expect(e.buyGenerator(g, k), k);
      expect(e.save.protoplasm, greaterThanOrEqualTo(0));
      expect(e.canAffordGenerator(g), isFalse);
    });
  });

  group('GameEngine 节点与倍率', () {
    test('解锁节点后全局倍率生效', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(protoplasm: 1000, generatorCounts: <String, int>{'g1': 10}),
      );
      expect(e.bioRatePerSecond, closeTo(10, 1e-9));
      final Node n1 = _content().node('n1')!;
      expect(e.unlockNode(n1), isTrue);
      expect(e.globalMultiplier, closeTo(2, 1e-9));
      expect(e.bioRatePerSecond, closeTo(20, 1e-9));
      // v1.13.6：解锁返还 25%（用户要求「解锁谱系要有奖励」）。
      // n1 成本 20 → 扣 20 回 5，1000 - 20 + 5 = 985。
      expect(e.unlockReward(n1), closeTo(5, 1e-9));
      expect(e.save.protoplasm, closeTo(985, 1e-9));
    });

    test('晶核倍率与节点倍率相乘', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(core: 100, protoplasm: 1000, unlockedNodeIds: <String>{'n1'}),
      );
      expect(e.prestigeMultiplier, closeTo(1.5, 1e-9));
      expect(e.globalMultiplier, closeTo(3.0, 1e-9));
    });

    test('符号未解锁时代产出为 0，解锁后节点提供符号', () {
      final ContentBundle c = _content();
      final GameEngine early = GameEngine(
        content: c,
        save: SaveV1(eraIndex: 7, unlockedNodeIds: <String>{'n2'}),
      );
      expect(early.symbolUnlocked, isFalse);
      expect(early.symbolRatePerSecond, 0);

      final GameEngine late = GameEngine(
        content: c,
        save: SaveV1(eraIndex: 8, unlockedNodeIds: <String>{'n2'}),
      );
      expect(late.symbolUnlocked, isTrue);
      expect(late.symbolRatePerSecond, closeTo(1, 1e-9));
    });
  });

  group('GameEngine 奇点重置', () {
    test('余额低于门槛时不可重置，pendingCore 为 0', () {
      final GameEngine e = GameEngine(content: _content(), save: SaveV1(protoplasm: 5e8));
      expect(e.canPrestige, isFalse);
      expect(e.pendingCore, 0);
      expect(e.prestige(), isNull);
      expect(e.save.prestigeCount, 0);
    });

    test('pendingCore = floor(sqrt(protoplasm / 门槛))', () {
      final GameEngine e = GameEngine(content: _content(), save: SaveV1(protoplasm: 4e9));
      expect(e.pendingCore, 2);
      final GameEngine e2 = GameEngine(content: _content(), save: SaveV1(protoplasm: 1e10));
      expect(e2.pendingCore, 3); // sqrt(10)=3.16 -> 3
    });

    test('重置后保留晶核与设置、清空本局进度', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(
          protoplasm: 1e10,
          core: 5,
          eraIndex: 6,
          prestigeCount: 1,
          generatorCounts: <String, int>{'g1': 30},
          unlockedNodeIds: <String>{'n1'},
          reducedMotion: true,
          colorBlindMode: true,
        ),
      );
      final SaveV1? after = e.prestige();
      expect(after, isNotNull);
      expect(e.save.core, closeTo(5 + 3, 1e-9));
      expect(e.save.prestigeCount, 2);
      expect(e.save.protoplasm, 0);
      expect(e.save.eraIndex, 1);
      expect(e.save.generatorCounts, isEmpty);
      expect(e.save.unlockedNodeIds, isEmpty);
      expect(e.save.reducedMotion, isTrue);
      expect(e.save.colorBlindMode, isTrue);
      expect(e.save.onboardingDone, isTrue);
    });
  });

  group('GameEngine 培养皿协同', () {
    GameEngine build(Map<String, List<double>> placed) => GameEngine(
          content: _content(),
          save: SaveV1(
            placed: placed,
            generatorCounts: <String, int>{'g1': 10},
          ),
        );

    test('空培养皿无协同', () {
      final GameEngine e = build(<String, List<double>>{});
      expect(e.synergyPairs, 0);
      expect(e.synergyMultiplier, 1);
      expect(e.globalMultiplier, closeTo(1, 1e-9));
    });

    test('相邻的不同物种记一对，加成 6%', () {
      final GameEngine e = build(<String, List<double>>{
        'g1': <double>[0.40, 0.40],
        'g2': <double>[0.50, 0.40],
      });
      expect(e.synergyPairs, 1);
      expect(e.synergyMultiplier, closeTo(1.06, 1e-9));
      expect(e.bioRatePerSecond, closeTo(10 * 1.06, 1e-6));
    });

    test('超出半径不算', () {
      final GameEngine e = build(<String, List<double>>{
        'g1': <double>[0.1, 0.1],
        'g2': <double>[0.9, 0.9],
      });
      expect(e.synergyPairs, 0);
    });

    test('同一 id 不会和自己配对', () {
      final GameEngine e = build(<String, List<double>>{
        'g1': <double>[0.4, 0.4],
      });
      expect(e.synergyPairs, 0);
    });

    test('三物种两两相邻 = 3 对', () {
      final GameEngine e = build(<String, List<double>>{
        'g1': <double>[0.40, 0.40],
        'g2': <double>[0.50, 0.40],
        'n1': <double>[0.45, 0.48],
      });
      expect(e.synergyPairs, 3);
      expect(e.synergyMultiplier, closeTo(1.18, 1e-9));
    });

    test('摆放会被夹到 0.02..0.98', () {
      final GameEngine e = build(<String, List<double>>{});
      e.placeInDish('g1', -3, 9);
      expect(e.save.placed['g1']![0], closeTo(0.02, 1e-9));
      expect(e.save.placed['g1']![1], closeTo(0.98, 1e-9));
      e.removeFromDish('g1');
      expect(e.save.placed, isEmpty);
    });
  });

  group('成就条件求值', () {
    test('识别 gen / node / currency / era', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(
          protoplasm: 100,
          symbol: 5,
          eraIndex: 3,
          generatorCounts: <String, int>{'g1': 4},
          unlockedNodeIds: <String>{'n1'},
        ),
      );
      expect(evaluateCondition('gen.g1 >= 3', e), isTrue);
      expect(evaluateCondition('gen.g1 >= 5', e), isFalse);
      expect(evaluateCondition('gen.g1', e), isTrue);
      expect(evaluateCondition('node.n1', e), isTrue);
      expect(evaluateCondition('node.n2', e), isFalse);
      expect(evaluateCondition('currency.protoplasm >= 100', e), isTrue);
      expect(evaluateCondition('currency.symbol >= 6', e), isFalse);
      expect(evaluateCondition('era >= 3', e), isTrue);
      expect(evaluateCondition('era >= 4', e), isFalse);
    });

    test('无法识别的条件返回 false 而不抛异常', () {
      final GameEngine e = GameEngine(content: _content());
      expect(evaluateCondition('whatever nonsense', e), isFalse);
      expect(isConditionSyntaxValid('whatever nonsense'), isFalse);
      expect(isConditionSyntaxValid('gen.g1 >= 3'), isTrue);
    });

    test('条件写成非数值也不会崩', () {
      final GameEngine e = GameEngine(content: _content());
      expect(evaluateCondition('gen.g1 >= abc', e), isFalse);
    });
  });

  group('条件进度（S4 进度条）', () {
    test('生成器数量条件给出 当前/目标 与比例', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(generatorCounts: <String, int>{'g1': 4}),
      );
      final ConditionProgress p = conditionProgress('gen.g1 >= 10', e)!;
      expect(p.current, 4);
      expect(p.target, 10);
      expect(p.ratio, closeTo(0.4, 1e-9));
      expect(p.remaining, 6);
      expect(p.met, isFalse);
    });

    test('进度条满与求值器判定一致（不会满了却没解锁）', () {
      for (final String cond in <String>[
        'gen.g1 >= 4',
        'gen.g1',
        'currency.protoplasm >= 100',
        'era >= 3',
      ]) {
        final GameEngine e = GameEngine(
          content: _content(),
          save: SaveV1(
            protoplasm: 100,
            eraIndex: 3,
            generatorCounts: <String, int>{'g1': 4},
          ),
        );
        final ConditionProgress p = conditionProgress(cond, e)!;
        expect(p.met, evaluateCondition(cond, e), reason: cond);
      }
    });

    test('节点条件是布尔型，只有 0 或 1', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(unlockedNodeIds: <String>{'n1'}),
      );
      final ConditionProgress yes = conditionProgress('node.n1', e)!;
      final ConditionProgress no = conditionProgress('node.n2', e)!;
      expect(yes.binary, isTrue);
      expect(yes.ratio, 1);
      expect(yes.met, isTrue);
      expect(no.ratio, 0);
      expect(no.met, isFalse);
    });

    test('超出目标时比例夹取到 1，不溢出', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(protoplasm: 1e12),
      );
      final ConditionProgress p =
          conditionProgress('currency.protoplasm >= 100', e)!;
      expect(p.ratio, 1.0);
      expect(p.remaining, 0);
    });

    test('无法识别的条件返回 null，不抛异常', () {
      final GameEngine e = GameEngine(content: _content());
      expect(conditionProgress('whatever nonsense', e), isNull);
      expect(conditionProgress('gen.g1 >= abc', e), isNull);
    });

    test('条件可读化：id 换成内容里的名称，不把裸 id 抛给玩家', () {
      final GameEngine e = GameEngine(content: _content());
      expect(describeCondition('gen.g1 >= 5', e), '拥有「渗口」× 5');
      expect(describeCondition('node.n1', e), '解锁「膜」');
      expect(describeCondition('currency.protoplasm >= 100', e), '原生质 ≥ 100');
      expect(describeCondition('era >= 3', e), '推进到第 3 时代');
      expect(describeCondition('whatever nonsense', e), 'whatever nonsense');
    });
  });

  group('GameEngine 时代推进', () {
    test('本时代节点未全解锁时不能推进', () {
      final GameEngine e = GameEngine(content: _content());
      expect(e.eraComplete, isFalse);
      expect(e.tryAdvanceEra(), isNull);
    });

    test('节点全解锁后可推进', () {
      final GameEngine e = GameEngine(
        content: _content(),
        save: SaveV1(unlockedNodeIds: <String>{'n1'}),
      );
      expect(e.eraComplete, isTrue);
      expect(e.tryAdvanceEra(), 2);
      expect(e.save.eraIndex, 2);
    });
  });
}
