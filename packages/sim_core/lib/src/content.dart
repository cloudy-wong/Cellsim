/// 内容模型与结构校验。
///
/// 设计铁律：新增内容 = 往 `assets/content/*.json` 加一行，**不改 Dart 代码**。
/// 因此本文件只描述「一行能表达什么」以及「哪些行组合是非法的」，
/// 不包含任何具体内容（名称、数值、配色一律来自 JSON）。
library;

import 'dart:math' as math;

import 'curves.dart';
import 'errors.dart';
import 'jsonl.dart';
import 'visual.dart';

/// L3 禁用词表。内容里出现任意一项即视为侵权风险，校验必须报错。
///
/// 注意：这里列的是**必须避免的专有表达**，不是公共知识。
/// 中生代、侏罗纪、寒武纪、灵长类、真核生物等地质/生物学术语属公共领域，不在表内。
///
/// 匹配语义有两档，不要混用：
/// - [kBannedTerms]：子串匹配（`contains`）。适用于「Cell to Singularity」
///   这类带空格的短语，中文与英文标点差异不影响命中。
/// - [kBannedWholeWordTerms]：整词匹配（两侧不能是字母/数字）。适用于
///   `Idea` 这类本身是常用英文词根的条目 —— 若用子串匹配，`ideal`
///   `identify` 之类无辜词会被误报，反而让校验器失去可信度。
const List<String> kBannedTerms = <String>[
  'Cell to Singularity',
  'Evolution Never Ends',
  '从细胞到奇点',
  '进化永无止境',
  'Semblance',
  'Entropy',
  'Metabit',
  'Entrobits',
  'Ideabits',
  'Mesozoic Valley',
];

/// 必须整词命中的 L3 禁用词（见 [kBannedTerms] 的两档匹配说明）。
const List<String> kBannedWholeWordTerms = <String>[
  'Idea',
];

/// 扫描时必须豁免的文件：按设计就要逐字包含禁用词。
///
/// 豁免项与理由写死在这里，不靠调用方传参，避免「多传一个参数就多漏一处」。
/// 每条豁免都会在 scan_banned 的输出里显式列出，便于审计。
const Map<String, String> kBannedScanExemptions = <String, String>{
  'packages/sim_core/lib/src/content.dart':
      '禁用词表定义处，必须逐字列出全部词条',
  'packages/sim_core/test/content_test.dart':
      '负例夹具：故意写入禁用词以验证校验器能报错',
};

/// 判断一段文本是否命中 L3 禁用词。
///
/// 校验器（validate_content）与扫描器（scan_banned）必须用**同一个**函数，
/// 否则会出现「校验器放过、扫描器报错」或反之的口径漂移。
///
/// 匹配规则见 [kBannedTerms] 与 [kBannedWholeWordTerms] 的说明。
bool containsBannedTerm(String haystack) {
  final String low = haystack.toLowerCase();
  for (final String term in kBannedTerms) {
    if (low.contains(term.toLowerCase())) return true;
  }
  for (final String term in kBannedWholeWordTerms) {
    if (_containsWholeWord(low, term.toLowerCase())) return true;
  }
  return false;
}

/// 返回第一个命中的禁用词；没有命中返回 null。
String? firstBannedTerm(String haystack) {
  final String low = haystack.toLowerCase();
  for (final String term in kBannedTerms) {
    if (low.contains(term.toLowerCase())) return term;
  }
  for (final String term in kBannedWholeWordTerms) {
    if (_containsWholeWord(low, term.toLowerCase())) return term;
  }
  return null;
}

/// 整词命中：词的左右两侧不能是字母或数字（`_` 也算词内字符）。
bool _containsWholeWord(String haystack, String word) {
  int from = 0;
  while (true) {
    final int at = haystack.indexOf(word, from);
    if (at < 0) return false;
    final bool leftOk = at == 0 || !_isWordChar(haystack[at - 1]);
    final int end = at + word.length;
    final bool rightOk =
        end >= haystack.length || !_isWordChar(haystack[end]);
    if (leftOk && rightOk) return true;
    from = at + 1;
  }
}

bool _isWordChar(String c) {
  final int code = c.codeUnitAt(0);
  return (code >= 0x30 && code <= 0x39) || // 0-9
      (code >= 0x41 && code <= 0x5A) || // A-Z
      (code >= 0x61 && code <= 0x7A) || // a-z
      c == '_';
}

/// 内容所属线索。
enum ContentLine {
  /// 生物线（原生质驱动）。
  bio,

  /// 符号线（符号驱动，第 8 时代起）。
  symbol;

  static ContentLine? tryParse(String raw) {
    for (final ContentLine l in ContentLine.values) {
      if (l.name == raw) return l;
    }
    return null;
  }
}

/// 时代。10 个为一局。
class Era {
  const Era({
    required this.index,
    required this.id,
    required this.name,
    required this.accent,
    this.lineNo = 0,
  });

  /// 1 起。决定横带顺序与解锁顺序。
  final int index;
  final String id;
  final String name;

  /// ARGB 强调色，切换时代时全局渐变到它。
  final int accent;

  /// 该行在源文件中的物理行号，仅供校验器报错定位。
  final int lineNo;

  factory Era.fromRow(LocatedRow row) {
    final String accentRaw = row.requireString('accent');
    if (!RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(accentRaw)) {
      throw ContentException(
        row.file,
        'accent 必须是 #RRGGBB，实际 "$accentRaw"',
        line: row.line,
      );
    }
    return Era(
      index: row.requireInt('index'),
      id: row.requireString('id'),
      name: row.requireString('name'),
      accent: 0xFF000000 | int.parse(accentRaw.substring(1), radix: 16),
      lineNo: row.line,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'index': index,
        'id': id,
        'name': name,
        'accent': '#${(accent & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
      };

  Era copyWith({String? name}) => Era(
        index: index,
        id: id,
        name: name ?? this.name,
        accent: accent,
        lineNo: lineNo,
      );
}

/// 生成器（自动产出单位）。
class Generator {
  const Generator({
    required this.id,
    required this.name,
    required this.era,
    required this.line,
    required this.baseCost,
    required this.costGrowth,
    required this.baseOutput,
    required this.requires,
    required this.visual,
    this.desc = '',
    this.lineNo = 0,
  });

  final String id;
  final String name;
  final int era;
  final ContentLine line;
  final double baseCost;
  final double costGrowth;
  final double baseOutput;
  final List<String> requires;
  final PortraitVisual visual;
  final String desc;

  /// 该行在源文件中的物理行号，仅供校验器报错定位。
  final int lineNo;

  /// 买第 n 个（n 从 0 计）的单价。
  double unitCost(int owned) =>
      Curves.unitCost(baseCost, costGrowth, owned);

  /// 买 [count] 个的总价。
  double bulkCost(int owned, int count) =>
      Curves.bulkCost(baseCost, costGrowth, owned, count);

  factory Generator.fromRow(LocatedRow row) {
    final ContentLine? line = ContentLine.tryParse(row.requireString('line'));
    if (line == null) {
      throw ContentException(
        row.file,
        'line 必须是 bio 或 symbol',
        line: row.line,
      );
    }
    return Generator(
      id: row.requireString('id'),
      name: row.requireString('name'),
      era: row.requireInt('era'),
      line: line,
      baseCost: row.requireDouble('baseCost'),
      costGrowth: row.requireDouble('costGrowth'),
      baseOutput: row.requireDouble('baseOutput'),
      requires: List<String>.unmodifiable(row.stringList('requires')),
      visual: PortraitVisual.fromRow(row),
      desc: row.optionalString('desc') ?? '',
      lineNo: row.line,
    );
  }

  Generator copyWith({String? name, String? desc}) => Generator(
        id: id,
        name: name ?? this.name,
        era: era,
        line: line,
        baseCost: baseCost,
        costGrowth: costGrowth,
        baseOutput: baseOutput,
        requires: requires,
        visual: visual,
        desc: desc ?? this.desc,
        lineNo: lineNo,
      );
}

/// 进化节点（一次性购买，解锁后提供倍率 / 解锁项 / 新货币等效果）。
class Node {
  const Node({
    required this.id,
    required this.name,
    required this.era,
    required this.line,
    required this.cost,
    required this.effect,
    required this.requires,
    required this.visual,
    this.desc = '',
    this.lineNo = 0,
  });

  final String id;
  final String name;
  final int era;
  final ContentLine line;
  final double cost;

  /// 效果标识，由内核解释。格式为 `key:value` 以 `;` 分隔，
  /// 目前支持 `multiplier:<倍数>` 与 `symbolRate:<每秒符号>`。
  /// 空字符串表示纯解锁型节点。
  final String effect;
  final List<String> requires;
  final PortraitVisual visual;
  final String desc;

  /// 解析后的效果表。避免每次求值都做字符串切分。
  Map<String, double> get effects {
    final Map<String, double> out = <String, double>{};
    for (final String part in effect.split(';')) {
      final int i = part.indexOf(':');
      if (i <= 0) continue;
      final double? v = double.tryParse(part.substring(i + 1).trim());
      if (v != null) out[part.substring(0, i).trim()] = v;
    }
    return out;
  }

  /// 该行在源文件中的物理行号，仅供校验器报错定位。
  final int lineNo;

  factory Node.fromRow(LocatedRow row) {
    final ContentLine? line = ContentLine.tryParse(row.requireString('line'));
    if (line == null) {
      throw ContentException(
        row.file,
        'line 必须是 bio 或 symbol',
        line: row.line,
      );
    }
    return Node(
      id: row.requireString('id'),
      name: row.requireString('name'),
      era: row.requireInt('era'),
      line: line,
      cost: row.requireDouble('cost'),
      effect: row.optionalString('effect') ?? '',
      requires: List<String>.unmodifiable(row.stringList('requires')),
      visual: PortraitVisual.fromRow(row),
      desc: row.optionalString('desc') ?? '',
      lineNo: row.line,
    );
  }

  Node copyWith({String? name, String? desc}) => Node(
        id: id,
        name: name ?? this.name,
        era: era,
        line: line,
        cost: cost,
        effect: effect,
        requires: requires,
        visual: visual,
        desc: desc ?? this.desc,
        lineNo: lineNo,
      );

  /// 解析形如 `multiplier:1.15` 的倍率效果；无效果或格式不符返回 1.0。
  double get multiplierEffect => effects['multiplier'] ?? 1;

  /// 每秒符号产出（文明节点侧）。未声明返回 0。
  double get symbolRateEffect => effects['symbolRate'] ?? 0;
}

/// 成就。
class Achievement {
  const Achievement({
    required this.id,
    required this.name,
    required this.condition,
    required this.visual,
    this.requiresNodes = const <String>[],
    this.era = 0,
    this.desc = '',
    this.lineNo = 0,
  });

  final String id;
  final String name;

  /// 条件表达式，由内核条件解释器求值（如 `gen.coccus.count>=10`）。
  final String condition;
  final PortraitVisual visual;

  /// 该成就语义上引用的节点 id；非空时必须全部存在。
  final List<String> requiresNodes;

  /// 所属时代（S4 分组用）。缺省为 0，表示未标注。
  final int era;

  /// 达成时的一句话描述。
  final String desc;

  /// 该行在源文件中的物理行号，仅供校验器报错定位。
  final int lineNo;

  factory Achievement.fromRow(LocatedRow row) {
    final Object? eraRaw = row.map['era'];
    return Achievement(
      id: row.requireString('id'),
      name: row.requireString('name'),
      condition: row.requireString('condition'),
      visual: PortraitVisual.fromRow(row),
      requiresNodes: List<String>.unmodifiable(row.stringList('nodes')),
      era: eraRaw is int ? eraRaw : 0,
      desc: row.optionalString('desc') ?? '',
      lineNo: row.line,
    );
  }

  Achievement copyWith({String? name, String? desc}) => Achievement(
        id: id,
        name: name ?? this.name,
        condition: condition,
        visual: visual,
        requiresNodes: requiresNodes,
        era: era,
        desc: desc ?? this.desc,
        lineNo: lineNo,
      );
}

/// 一份完整内容集的只读视图 + 结构校验。
class ContentBundle {
  ContentBundle({
    required List<Era> eras,
    required List<Generator> generators,
    required List<Node> nodes,
    required List<Achievement> achievements,
    this.erasFile = 'assets/content/eras.json',
    this.generatorsFile = 'assets/content/generators.json',
    this.nodesFile = 'assets/content/nodes.json',
    this.achievementsFile = 'assets/content/achievements.json',
  })  : eras = List<Era>.unmodifiable(
            eras..sort((Era a, Era b) => a.index.compareTo(b.index))),
        generators = List<Generator>.unmodifiable(generators),
        nodes = List<Node>.unmodifiable(nodes),
        achievements = List<Achievement>.unmodifiable(achievements);

  final List<Era> eras;
  final List<Generator> generators;
  final List<Node> nodes;
  final List<Achievement> achievements;

  /// 校验报错时使用的真实文件路径（随调用方传入，不硬编码）。
  final String erasFile;
  final String generatorsFile;
  final String nodesFile;
  final String achievementsFile;

  ContentBundle copyWith({
    List<Era>? eras,
    List<Generator>? generators,
    List<Node>? nodes,
    List<Achievement>? achievements,
  }) =>
      ContentBundle(
        eras: eras ?? this.eras,
        generators: generators ?? this.generators,
        nodes: nodes ?? this.nodes,
        achievements: achievements ?? this.achievements,
        erasFile: erasFile,
        generatorsFile: generatorsFile,
        nodesFile: nodesFile,
        achievementsFile: achievementsFile,
      );

  late final Map<String, Generator> generatorById = <String, Generator>{
    for (final Generator g in generators) g.id: g,
  };

  late final Map<String, Node> nodeById = <String, Node>{
    for (final Node n in nodes) n.id: n,
  };

  late final Map<int, Era> eraByIndex = <int, Era>{
    for (final Era e in eras) e.index: e,
  };

  Generator? generator(String id) => generatorById[id];
  Node? node(String id) => nodeById[id];

  /// 生产用入口：解析各文件的 JSONL 文本，任何坏行抛首个 [ContentException]。
  static ContentBundle parse({
    required String erasSource,
    required String generatorsSource,
    required String nodesSource,
    required String achievementsSource,
    String erasFile = 'assets/content/eras.json',
    String generatorsFile = 'assets/content/generators.json',
    String nodesFile = 'assets/content/nodes.json',
    String achievementsFile = 'assets/content/achievements.json',
  }) {
    return ContentBundle(
      eras: parseJsonl(erasSource, erasFile).map(Era.fromRow).toList(),
      generators: parseJsonl(generatorsSource, generatorsFile)
          .map(Generator.fromRow)
          .toList(),
      nodes: parseJsonl(nodesSource, nodesFile).map(Node.fromRow).toList(),
      achievements: parseJsonl(achievementsSource, achievementsFile)
          .map(Achievement.fromRow)
          .toList(),
      erasFile: erasFile,
      generatorsFile: generatorsFile,
      nodesFile: nodesFile,
      achievementsFile: achievementsFile,
    );
  }

  /// 七条结构校验，返回全部问题（不短路，便于一次改完）。
  List<ContentException> validate() {
    final List<ContentException> errors = <ContentException>[];
    const String file = 'content';

    // 0. id 唯一
    _checkUniqueIds(errors);

    // 1. requires 指向存在 id
    for (final Generator g in generators) {
      for (final String r in g.requires) {
        if (!generatorById.containsKey(r)) {
          errors.add(ContentException(
            generatorsFile,
            '生成器 "${g.id}" 的 requires 指向不存在的生成器 "$r"',
            line: g.lineNo > 0 ? g.lineNo : null,
          ));
        }
      }
    }
    for (final Node n in nodes) {
      for (final String r in n.requires) {
        if (!nodeById.containsKey(r) && !generatorById.containsKey(r)) {
          errors.add(ContentException(
            nodesFile,
            '节点 "${n.id}" 的 requires 指向不存在的 id "$r"',
            line: n.lineNo > 0 ? n.lineNo : null,
          ));
        }
      }
    }

    // 2. requires 无环（生成器与节点合并成一张图检测）
    final Map<String, List<String>> graph = <String, List<String>>{
      for (final Generator g in generators)
        'gen:${g.id}': g.requires.map((String r) => 'gen:$r').toList(),
      for (final Node n in nodes)
        'node:${n.id}': n.requires
            .map((String r) => nodeById.containsKey(r) ? 'node:$r' : 'gen:$r')
            .toList(),
    };
    final List<String>? cycle = _findCycle(graph);
    if (cycle != null) {
      errors.add(ContentException(file, 'requires 存在环：${cycle.join(' → ')}'));
    }

    // 3. 每个时代至少 1 个可解锁生成器，且 era 必须存在
    final Set<int> eraIndexes = eraByIndex.keys.toSet();
    if (eras.isEmpty) {
      errors.add(const ContentException(file, 'eras 为空，至少需要 1 个时代'));
    }
    for (final int e in eraIndexes) {
      final bool hasGen = generators.any((Generator g) => g.era == e);
      if (!hasGen) {
        errors.add(ContentException(
          generatorsFile,
          '时代 $e 没有任何生成器（违反「每时代至少 1 个可解锁生成器」）',
        ));
      }
    }
    for (final Generator g in generators) {
      if (!eraIndexes.contains(g.era)) {
        errors.add(ContentException(
          generatorsFile,
          '生成器 "${g.id}" 的 era=${g.era} 不存在',
          line: g.lineNo > 0 ? g.lineNo : null,
        ));
      }
    }
    for (final Node n in nodes) {
      if (!eraIndexes.contains(n.era)) {
        errors.add(ContentException(
          nodesFile,
          '节点 "${n.id}" 的 era=${n.era} 不存在',
          line: n.lineNo > 0 ? n.lineNo : null,
        ));
      }
    }

    // 4. 成就引用的节点存在；条件不得为空
    for (final Achievement a in achievements) {
      for (final String nid in a.requiresNodes) {
        if (!nodeById.containsKey(nid)) {
          errors.add(ContentException(
            achievementsFile,
            '成就 "${a.id}" 引用了不存在的节点 "$nid"',
            line: a.lineNo > 0 ? a.lineNo : null,
          ));
        }
      }
      if (a.condition.trim().isEmpty) {
        errors.add(ContentException(
          achievementsFile,
          '成就 "${a.id}" 的 condition 为空',
          line: a.lineNo > 0 ? a.lineNo : null,
        ));
      }
    }

    // 5. 成本单调递增（按文件撰写顺序，不排序——排序会让检查恒真）
    for (final Generator g in generators) {
      final int? ln = g.lineNo > 0 ? g.lineNo : null;
      if (g.baseCost <= 0) {
        errors.add(ContentException(
          generatorsFile,
          '生成器 "${g.id}" 的 baseCost 必须 > 0',
          line: ln,
        ));
      }
      if (g.costGrowth < Curves.minCostGrowth ||
          g.costGrowth > Curves.maxCostGrowth) {
        errors.add(ContentException(
          generatorsFile,
          '生成器 "${g.id}" 的 costGrowth=${g.costGrowth} 超出 '
          '[${Curves.minCostGrowth}, ${Curves.maxCostGrowth}]',
          line: ln,
        ));
      }
      if (g.baseOutput < 0) {
        errors.add(ContentException(
          generatorsFile,
          '生成器 "${g.id}" 的 baseOutput 不能为负',
          line: ln,
        ));
      }
    }
    final List<int> orderedEra = eraIndexes.toList()..sort();
    for (final ContentLine line in ContentLine.values) {
      // 按撰写顺序（era 升序 + 同 era 保持文件顺序）检查，跨时代也须递增
      double last = -1;
      for (final int e in orderedEra) {
        for (final Node n in nodes.where(
          (Node n) => n.era == e && n.line == line,
        )) {
          final int? ln = n.lineNo > 0 ? n.lineNo : null;
          if (n.cost <= 0) {
            errors.add(ContentException(
              nodesFile,
              '节点 "${n.id}" 的 cost 必须 > 0',
              line: ln,
            ));
          } else if (n.cost < last) {
            errors.add(ContentException(
              nodesFile,
              '节点 "${n.id}" 的 cost=${n.cost} 小于同线前一个节点成本 $last'
              '（成本须单调递增）',
              line: ln,
            ));
          } else {
            last = n.cost;
          }
        }
      }
    }

    // 6. visual.form 在枚举内 —— 解析期已保证，这里做兜底断言
    for (final Generator g in generators) {
      if (!PortraitForm.values.contains(g.visual.form)) {
        errors.add(ContentException(
          generatorsFile,
          '生成器 "${g.id}" 的 visual.form 不在枚举内',
          line: g.lineNo > 0 ? g.lineNo : null,
        ));
      }
    }
    for (final Node n in nodes) {
      if (!PortraitForm.values.contains(n.visual.form)) {
        errors.add(ContentException(
          nodesFile,
          '节点 "${n.id}" 的 visual.form 不在枚举内',
          line: n.lineNo > 0 ? n.lineNo : null,
        ));
      }
    }

    // 7. 名称与文案不得含 L3 禁用词
    for (final Generator g in generators) {
      _checkBanned(
          errors, generatorsFile, g.id, g.name, g.desc, g.lineNo);
    }
    for (final Node n in nodes) {
      _checkBanned(
          errors, nodesFile, n.id, n.name, n.desc, n.lineNo);
    }
    for (final Achievement a in achievements) {
      _checkBanned(
          errors, achievementsFile, a.id, a.name, '', a.lineNo);
    }
    for (final Era e in eras) {
      _checkBanned(errors, erasFile, e.id, e.name, '', e.lineNo);
    }

    return errors;
  }

  /// 校验并在有问题时抛出首个异常，供 UI 启动期快速失败。
  void validateOrThrow() {
    final List<ContentException> errors = validate();
    if (errors.isNotEmpty) throw errors.first;
  }

  void _checkUniqueIds(List<ContentException> errors) {
    final Map<String, int> seen = <String, int>{};
    void check(String file, String id, String kind, int lineNo) {
      final int? first = seen[id];
      if (first != null) {
        errors.add(ContentException(
          file,
          '$kind id 重复："$id"（首次出现于第 $first 行）',
          line: lineNo > 0 ? lineNo : null,
        ));
      } else {
        seen[id] = lineNo;
      }
    }

    for (final Era e in eras) {
      check(erasFile, e.id, '时代', e.lineNo);
    }
    for (final Generator g in generators) {
      check(generatorsFile, g.id, '生成器', g.lineNo);
    }
    for (final Node n in nodes) {
      check(nodesFile, n.id, '节点', n.lineNo);
    }
    for (final Achievement a in achievements) {
      check(achievementsFile, a.id, '成就', a.lineNo);
    }
  }

  void _checkBanned(
    List<ContentException> errors,
    String file,
    String id,
    String name,
    String desc,
    int lineNo,
  ) {
    final String haystack = '$name $desc';
    // 一次报出所有命中的词（与修复前一致），但匹配语义统一走
    // firstBannedTerm/containsBannedTerm，避免校验器与扫描器口径漂移。
    final List<String> hits = <String>[];
    for (final String term in kBannedTerms) {
      if (haystack.toLowerCase().contains(term.toLowerCase())) hits.add(term);
    }
    for (final String term in kBannedWholeWordTerms) {
      if (_containsWholeWord(haystack.toLowerCase(), term.toLowerCase())) {
        hits.add(term);
      }
    }
    for (final String hit in hits) {
      errors.add(ContentException(
        file,
        '"$id" 命中 L3 禁用词 "$hit"',
        line: lineNo > 0 ? lineNo : null,
      ));
    }
  }
}

/// 返回任意一个环（节点标签列表），无环返回 null。DFS 三色标记。
List<String>? _findCycle(Map<String, List<String>> graph) {
  final Map<String, int> state = <String, int>{}; // 0 未访问 / 1 访问中 / 2 完成
  final List<String> stack = <String>[];

  List<String>? visit(String node) {
    state[node] = 1;
    stack.add(node);
    for (final String next in graph[node] ?? const <String>[]) {
      if (!graph.containsKey(next)) continue;
      final int s = state[next] ?? 0;
      if (s == 1) {
        final int at = stack.indexOf(next);
        return <String>[...stack.sublist(at), next];
      }
      if (s == 0) {
        final List<String>? found = visit(next);
        if (found != null) return found;
      }
    }
    stack.removeLast();
    state[node] = 2;
    return null;
  }

  for (final String node in graph.keys) {
    if ((state[node] ?? 0) == 0) {
      final List<String>? found = visit(node);
      if (found != null) return found;
    }
  }
  return null;
}

/// 便捷：把 double 夹到区间内（供 UI 与平衡脚本共用）。
double clampD(double v, double lo, double hi) => math.min(math.max(v, lo), hi);
