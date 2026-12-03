/// 生物构成层级（表现层拓扑）。
///
/// 为什么在代码里而不进 assets/content/*.json：
///   内容行（节点/生成器/成就/时代/配色/肖像参数）已被 M7 冻结，且
///   check_quota / validate_content 的配额口径不认识「构成关系」这种新行。
///   这里只描述**结构**（谁由谁组成、叫什么、画成什么形状），
///   所有颜色仍由调用方从内容的 `visual.palette` 传入，不复制任何内容数值。
///
/// 层级方向（自上而下，父 → 子）：
///   organism 个体 → system 系统 → tissue 组织 → cell 细胞 → organelle 细胞器
/// 单细胞生物直接从 cell 起；群体生物（cluster）从 tissue 起。
/// 每个节点都有 id / 名称 / 形状 / 子集合，点击父节点才展开子节点。
library;

import 'package:sim_core/sim_core.dart';

/// 构成层级。序号即展开深度，用于「一次只展开下一层」。
enum CompositionTier {
  organism,
  system,
  tissue,
  cell,
  organelle;

  String get label => switch (this) {
    CompositionTier.organism => '个体',
    CompositionTier.system => '系统',
    CompositionTier.tissue => '组织',
    CompositionTier.cell => '细胞',
    CompositionTier.organelle => '细胞器',
  };
}

/// 一个可展开的构成节点。
class CompositionPart {
  const CompositionPart({
    required this.id,
    required this.name,
    required this.shape,
    required this.tier,
    this.children = const <CompositionPart>[],
  });

  final String id;
  final String name;

  /// 绘制形状键，见 lib/painting/composition_painter.dart。
  final String shape;
  final CompositionTier tier;
  final List<CompositionPart> children;

  /// 一句话介绍（v1.13，用户诉求 3：点开结构只有图形没有文字）。
  /// 纯表现层文案，不参与任何数值与判定；内容行仍保持冻结。
  String get desc => _descriptions[id] ?? '';

  static const Map<String, String> _descriptions = <String, String>{
    'root.organism': '由系统、组织、细胞层层组成的完整个体。',
    'root.colony': '多个个体黏连成团，个体之间开始出现分工。',
    'root.cell': '一个细胞就是全部：膜、细胞质、核与细胞器。',
    'org.membrane': '磷脂双分子层，把内与外分开，物质只能经它进出。',
    'org.nucleus': '双层核膜包住遗传物质，复制与转录都在这里发生。',
    'org.mitochondrion': '内膜折成嵴，把质子梯度换成 ATP，是细胞的能量车间。',
    'org.ribosome': '按信使序列把氨基酸接成肽链，蛋白质在这里成形。',
    'org.vacuole': '一层膜围出的储库，存水、离子与待分解的产物。',
    'cel.epithelium': '扁平而紧密地排列，铺成一层界面，负责隔离与交换。',
    'cel.cardiac': '分支相连、带横纹，靠电信号同步收缩。',
    'cel.smooth': '梭形无横纹，缓慢持续地收缩，推动管腔里的内容物。',
    'cel.neural': '胞体伸出树突与轴突，把电信号递给下一个细胞。',
    'cel.connective': '分泌胶原与矿物基质，最终把自己埋进骨组织。',
    'tis.epithelium': '一层细胞加一层基底膜，覆盖体表与腔道内壁。',
    'tis.cardiac': '心肌细胞首尾相接，形成能整体传导的合胞层。',
    'tis.smooth': '梭形细胞成束排列，管壁靠它改变口径。',
    'tis.neural': '神经元与胶质细胞共存，一个传导，一个支持。',
    'tis.connective': '细胞少、基质多，起连接、支撑与填充作用。',
    'sys.circulation': '心泵加血管网，把物质送到每一个细胞。',
    'sys.nervous': '中枢与外围神经，收集信号并发出指令。',
    'sys.digestive': '一条盘曲的管道，把大分子拆成可吸收的小分子。',
    'sys.skeletal': '长骨与关节构成支架，同时储存矿物。',
  };
}

/// 构成目录。全部为程序化定义，无外部资源、无随机。
class CompositionCatalog {
  const CompositionCatalog._();

  static const CompositionPart _membrane = CompositionPart(
    id: 'org.membrane',
    name: '细胞膜',
    shape: 'membrane',
    tier: CompositionTier.organelle,
  );
  static const CompositionPart _nucleus = CompositionPart(
    id: 'org.nucleus',
    name: '细胞核',
    shape: 'nucleus',
    tier: CompositionTier.organelle,
  );
  static const CompositionPart _mitochondrion = CompositionPart(
    id: 'org.mitochondrion',
    name: '线粒体',
    shape: 'mitochondrion',
    tier: CompositionTier.organelle,
  );
  static const CompositionPart _ribosome = CompositionPart(
    id: 'org.ribosome',
    name: '核糖体',
    shape: 'ribosome',
    tier: CompositionTier.organelle,
  );
  static const CompositionPart _vacuole = CompositionPart(
    id: 'org.vacuole',
    name: '液泡',
    shape: 'vacuole',
    tier: CompositionTier.organelle,
  );

  static const List<CompositionPart> _organelles = <CompositionPart>[
    _membrane,
    _nucleus,
    _mitochondrion,
    _ribosome,
    _vacuole,
  ];

  static const CompositionPart _cellEpithelium = CompositionPart(
    id: 'cel.epithelium',
    name: '上皮细胞',
    shape: 'cell',
    tier: CompositionTier.cell,
    children: _organelles,
  );
  static const CompositionPart _cellCardiac = CompositionPart(
    id: 'cel.cardiac',
    name: '心肌细胞',
    shape: 'cell',
    tier: CompositionTier.cell,
    children: _organelles,
  );
  static const CompositionPart _cellSmooth = CompositionPart(
    id: 'cel.smooth',
    name: '平滑肌细胞',
    shape: 'cell',
    tier: CompositionTier.cell,
    children: _organelles,
  );
  static const CompositionPart _cellNeural = CompositionPart(
    id: 'cel.neural',
    name: '神经元',
    shape: 'cell',
    tier: CompositionTier.cell,
    children: _organelles,
  );
  static const CompositionPart _cellConnective = CompositionPart(
    id: 'cel.connective',
    name: '成骨细胞',
    shape: 'cell',
    tier: CompositionTier.cell,
    children: _organelles,
  );

  static const CompositionPart _epithelium = CompositionPart(
    id: 'tis.epithelium',
    name: '上皮组织',
    shape: 'epithelium',
    tier: CompositionTier.tissue,
    children: <CompositionPart>[_cellEpithelium],
  );
  static const CompositionPart _cardiac = CompositionPart(
    id: 'tis.cardiac',
    name: '心肌组织',
    shape: 'muscle',
    tier: CompositionTier.tissue,
    children: <CompositionPart>[_cellCardiac],
  );
  static const CompositionPart _smooth = CompositionPart(
    id: 'tis.smooth',
    name: '平滑肌组织',
    shape: 'muscle',
    tier: CompositionTier.tissue,
    children: <CompositionPart>[_cellSmooth],
  );
  static const CompositionPart _neural = CompositionPart(
    id: 'tis.neural',
    name: '神经组织',
    shape: 'nerve',
    tier: CompositionTier.tissue,
    children: <CompositionPart>[_cellNeural],
  );
  static const CompositionPart _connective = CompositionPart(
    id: 'tis.connective',
    name: '结缔组织',
    shape: 'connective',
    tier: CompositionTier.tissue,
    children: <CompositionPart>[_cellConnective],
  );

  static const CompositionPart _circulation = CompositionPart(
    id: 'sys.circulation',
    name: '循环系统',
    shape: 'vessel',
    tier: CompositionTier.system,
    children: <CompositionPart>[_epithelium, _cardiac],
  );
  static const CompositionPart _nervous = CompositionPart(
    id: 'sys.nervous',
    name: '神经系统',
    shape: 'neuron',
    tier: CompositionTier.system,
    children: <CompositionPart>[_neural],
  );
  static const CompositionPart _digestive = CompositionPart(
    id: 'sys.digestive',
    name: '消化系统',
    shape: 'tube',
    tier: CompositionTier.system,
    children: <CompositionPart>[_epithelium, _smooth],
  );
  static const CompositionPart _skeletal = CompositionPart(
    id: 'sys.skeletal',
    name: '骨骼系统',
    shape: 'bone',
    tier: CompositionTier.system,
    children: <CompositionPart>[_connective],
  );

  static const List<CompositionPart> _systems = <CompositionPart>[
    _circulation,
    _nervous,
    _digestive,
    _skeletal,
  ];

  /// 多细胞个体的根：展开得到四个系统。
  static const CompositionPart organismRoot = CompositionPart(
    id: 'root.organism',
    name: '个体',
    shape: 'organism',
    tier: CompositionTier.organism,
    children: _systems,
  );

  /// 群体的根：群体本身没有系统，直接由组织构成。
  static const CompositionPart colonyRoot = CompositionPart(
    id: 'root.colony',
    name: '群体',
    shape: 'colony',
    tier: CompositionTier.organism,
    children: <CompositionPart>[_epithelium, _connective, _neural],
  );

  /// 单细胞的根：展开直接得到细胞器。
  static const CompositionPart cellRoot = CompositionPart(
    id: 'root.cell',
    name: '单细胞',
    shape: 'cell',
    tier: CompositionTier.cell,
    children: _organelles,
  );

  /// 根据肖像形态选根。不含数值判断，只按 form 分类。
  static CompositionPart rootFor(PortraitVisual visual) {
    switch (visual.form) {
      case PortraitForm.blob:
      case PortraitForm.coccus:
      case PortraitForm.bacillus:
      case PortraitForm.spiral:
        return cellRoot;
      case PortraitForm.cluster:
        return colonyRoot;
      default:
        return organismRoot;
    }
  }

  /// 按 id 找节点（含根）。找不到返回 null。
  static CompositionPart? find(String id) {
    if (id == organismRoot.id) return organismRoot;
    if (id == colonyRoot.id) return colonyRoot;
    if (id == cellRoot.id) return cellRoot;
    for (final CompositionPart c in <CompositionPart>[
      organismRoot,
      colonyRoot,
      cellRoot,
    ]) {
      final CompositionPart? hit = _findIn(c, id);
      if (hit != null) return hit;
    }
    return null;
  }

  static CompositionPart? _findIn(CompositionPart node, String id) {
    if (node.id == id) return node;
    for (final CompositionPart child in node.children) {
      final CompositionPart? hit = _findIn(child, id);
      if (hit != null) return hit;
    }
    return null;
  }
}
