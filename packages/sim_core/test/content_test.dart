import 'package:sim_core/sim_core.dart';
import 'package:test/test.dart';

/// 合法的最小内容集：1 个时代、1 个生成器、1 个节点、1 个成就。
String _eras() => '{"index":1,"id":"era1","name":"原始汤","accent":"#3FBFA0"}';

String _gens() =>
    '{"id":"g1","name":"热泉孔","era":1,"line":"bio","baseCost":10,'
    '"costGrowth":1.10,"baseOutput":0.5,"requires":[],'
    '"visual":{"form":"blob","palette":["#46C2B0","#1B242D"],"organs":["nucleus"],'
    '"ornament":"none","size":1.0,"motion":"pulse"}}';

String _nodes() =>
    '{"id":"n1","name":"原始膜","era":1,"line":"bio","cost":25,"effect":"multiplier:1.15",'
    '"requires":[],"visual":{"form":"coccus","palette":["#3FBFA0","#131A21"],"organs":[],'
    '"ornament":"cilia","size":0.9,"motion":"drift"}}';

String _ach() =>
    '{"id":"a1","name":"第一次分裂","condition":"g1.count>=1","nodes":["n1"],'
    '"visual":{"form":"coccus","palette":["#4CAF7D","#131A21"],"organs":[],'
    '"ornament":"none","size":0.8,"motion":"pulse"}}';

ContentBundle _bundle({
  String? eras,
  String? gens,
  String? nodes,
  String? ach,
}) {
  return ContentBundle.parse(
    erasSource: eras ?? _eras(),
    generatorsSource: gens ?? _gens(),
    nodesSource: nodes ?? _nodes(),
    achievementsSource: ach ?? _ach(),
  );
}

void main() {
  group('JSONL 解析', () {
    test('忽略空行与注释行，行号保持物理行号', () {
      final List<LocatedRow> rows = parseJsonl(
        '// 头部注释\n\n{"id":"a"}\n   \n{"id":"b"}\n',
        'x.json',
      );
      expect(rows.length, 2);
      expect(rows[0].line, 3);
      expect(rows[1].line, 5);
      expect(rows[0].where, 'x.json:3');
    });

    test('坏行报出文件名与行号', () {
      expect(
        () => parseJsonl('{"id":"a"}\n{id:"b"}\n', 'assets/content/x.json'),
        throwsA(
          isA<ContentException>()
              .having((ContentException e) => e.file, 'file', 'assets/content/x.json')
              .having((ContentException e) => e.line, 'line', 2),
        ),
      );
    });

    test('跨行对象不被接受', () {
      expect(
        () => parseJsonl('{\n"id":"a"\n}\n', 'x.json'),
        throwsA(isA<ContentException>()),
      );
    });
  });

  group('PortraitVisual', () {
    test('合法行解析成功且色值转 ARGB', () {
      final LocatedRow row = parseJsonl(_gens(), 'g.json').single;
      final PortraitVisual v = PortraitVisual.fromRow(row);
      expect(v.form, PortraitForm.blob);
      expect(v.palette.length, 2);
      expect(v.palette.first, 0xFF46C2B0);
      expect(v.organs, <OrganKind>[OrganKind.nucleus]);
      expect(v.motion, PortraitMotion.pulse);
    });

    test('12 种 form 全部可解析', () {
      for (final PortraitForm f in PortraitForm.values) {
        expect(PortraitForm.tryParse(f.name), f);
      }
      expect(PortraitForm.values.length, 12);
    });

    test('非法 form 抛带行号的异常', () {
      final String bad = _gens().replaceFirst('"blob"', '"amoeba3d"');
      expect(
        () => Generator.fromRow(parseJsonl(bad, 'g.json').single),
        throwsA(isA<ContentException>()
            .having((ContentException e) => e.line, 'line', 1)
            .having((ContentException e) => e.message, 'msg', contains('枚举'))),
      );
    });

    test('palette 少于 2 色被拒', () {
      final String bad = _gens().replaceFirst('["#46C2B0","#1B242D"]', '["#46C2B0"]');
      expect(
        () => Generator.fromRow(parseJsonl(bad, 'g.json').single),
        throwsA(isA<ContentException>()),
      );
    });

    test('size 越界被拒', () {
      final String bad = _gens().replaceFirst('"size":1.0', '"size":2.5');
      expect(
        () => Generator.fromRow(parseJsonl(bad, 'g.json').single),
        throwsA(isA<ContentException>()
            .having((ContentException e) => e.message, 'msg', contains('超出'))),
      );
    });

    test('seedFromId 稳定且区分 id', () {
      expect(seedFromId('n1'), seedFromId('n1'));
      expect(seedFromId('n1'), isNot(seedFromId('n2')));
      expect(seedFromId('n1'), inInclusiveRange(0, 0xFFFFFFFF));
    });
  });

  group('ContentBundle 七条校验', () {
    test('合法内容集无错误', () {
      expect(_bundle().validate(), isEmpty);
    });

    test('requires 指向不存在 id', () {
      final String badGen = _gens().replaceFirst('"requires":[]', '"requires":["ghost"]');
      final List<ContentException> errors = _bundle(gens: badGen).validate();
      expect(errors.length, 1);
      expect(errors.single.message, contains('ghost'));
    });

    test('requires 成环被检出', () {
      final String g1 = _gens().replaceFirst('"requires":[]', '"requires":["g2"]');
      final String g2 = _gens()
          .replaceFirst('"id":"g1"', '"id":"g2"')
          .replaceFirst('"requires":[]', '"requires":["g1"]');
      final List<ContentException> errors =
          _bundle(gens: '$g1\n$g2').validate();
      expect(errors.any((ContentException e) => e.message.contains('环')), isTrue);
    });

    test('时代缺生成器被检出', () {
      final String eras2 = '${_eras()}\n'
          '{"index":2,"id":"era2","name":"单细胞","accent":"#46C2B0"}';
      final List<ContentException> errors = _bundle(eras: eras2).validate();
      expect(
        errors.any((ContentException e) => e.message.contains('时代 2')), true);
    });

    test('成就引用不存在节点被检出', () {
      final String bad = _ach().replaceFirst('"nodes":["n1"]', '"nodes":["ghost"]');
      final List<ContentException> errors = _bundle(ach: bad).validate();
      expect(errors.single.message, contains('ghost'));
    });

    test('costGrowth 越界被检出', () {
      final String bad = _gens().replaceFirst('"costGrowth":1.10', '"costGrowth":1.40');
      final List<ContentException> errors = _bundle(gens: bad).validate();
      expect(
        errors.any((ContentException e) => e.message.contains('costGrowth')), isTrue);
    });

    test('节点成本非单调递增被检出', () {
      final String n2 = _nodes()
          .replaceFirst('"id":"n1"', '"id":"n2"')
          .replaceFirst('"name":"原始膜"', '"name":"第二膜"')
          .replaceFirst('"cost":25', '"cost":10');
      final List<ContentException> errors = _bundle(nodes: '${_nodes()}\n$n2').validate();
      expect(
        errors.any((ContentException e) => e.message.contains('单调递增')), isTrue);
    });

    test('L3 禁用词命中被检出', () {
      final String bad = _nodes().replaceFirst('"name":"原始膜"', '"name":"Metabit 阀"');
      final List<ContentException> errors = _bundle(nodes: bad).validate();
      expect(
        errors.any((ContentException e) => e.message.contains('L3 禁用词')), isTrue);
    });

    test('id 重复被检出', () {
      final List<ContentException> errors = _bundle(nodes: '${_nodes()}\n${_nodes()}').validate();
      expect(
        errors.any((ContentException e) => e.message.contains('重复')), isTrue);
    });

    test('validateOrThrow 抛首个错误', () {
      final String bad = _gens().replaceFirst('"requires":[]', '"requires":["ghost"]');
      expect(() => _bundle(gens: bad).validateOrThrow(),
          throwsA(isA<ContentException>()));
    });
  });

  group('L3 禁用词匹配语义', () {
    test('L3 词表覆盖 AGENT_PROMPT 明列的 11 项（含 Idea）', () {
      // 逐项核对 AGENT_PROMPT §L3 的词表，防止词表被裁剪。
      const List<String> required = <String>[
        'Cell to Singularity',
        'Evolution Never Ends',
        '从细胞到奇点',
        '进化永无止境',
        'Semblance',
        'Entropy',
        'Idea',
        'Metabit',
        'Entrobits',
        'Ideabits',
        'Mesozoic Valley',
      ];
      final List<String> all = <String>[...kBannedTerms, ...kBannedWholeWordTerms];
      for (final String term in required) {
        expect(all, contains(term), reason: '禁用词表缺少 "$term"');
      }
    });

    test('Idea 走整词匹配：ideal / identify / radio 不误报', () {
      expect(containsBannedTerm('Idea 阀'), isTrue);
      expect(containsBannedTerm('the Idea'), isTrue);
      expect(containsBannedTerm('IDEA'), isTrue);
      expect(containsBannedTerm('ideal membrane'), isFalse);
      expect(containsBannedTerm('identify the sample'), isFalse);
      expect(containsBannedTerm('radio signal'), isFalse);
    });

    test('子串词条仍按子串命中（不受整词规则影响）', () {
      expect(containsBannedTerm('前缀 Cell to Singularity 后缀'), isTrue);
      expect(containsBannedTerm('进化永无止境'), isTrue);
      expect(containsBannedTerm('Semblance'), isTrue);
    });

    test('firstBannedTerm 返回命中的词，无命中返回 null', () {
      expect(firstBannedTerm('普通节点名称'), isNull);
      expect(firstBannedTerm('含有 Semblance 的名称'), 'Semblance');
      expect(firstBannedTerm('含有 Idea 的名称'), 'Idea');
    });

    test('校验器能检出 Idea（内容层）', () {
      final String bad =
          _nodes().replaceFirst('"name":"原始膜"', '"name":"原始膜 Idea 阀"');
      final List<ContentException> errors = _bundle(nodes: bad).validate();
      expect(
        errors.any((ContentException e) => e.message.contains('禁用词 "Idea"')),
        isTrue);
    });
  });
}
