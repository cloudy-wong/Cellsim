/// 参数化肖像的**数据结构**（不含任何绘制代码）。
///
/// 绘制必须在 app 层的 `CellPortrait` 里做；本文件只负责：
/// 1. 定义 12 种 form 与修饰项的枚举；
/// 2. 从内容 JSON 的一行解析出 [PortraitVisual]；
/// 3. 由内容 id 生成**稳定**的随机种子（同一节点每次渲染必须一致）。
library;

import 'errors.dart';
import 'jsonl.dart';

/// 肖像形态。与 UI 规格 §2 的 12 种 form 一一对应。
enum PortraitForm {
  blob,
  coccus,
  bacillus,
  spiral,
  cluster,
  fish,
  tetrapod,
  dino,
  mammal,
  primate,
  building,
  singularity;

  static PortraitForm? tryParse(String raw) {
    for (final PortraitForm f in PortraitForm.values) {
      if (f.name == raw) return f;
    }
    return null;
  }
}

/// 内部细胞器（0–3 项）。
enum OrganKind {
  nucleus,
  mito,
  vacuole,
  ribosome;

  static OrganKind? tryParse(String raw) {
    for (final OrganKind o in OrganKind.values) {
      if (o.name == raw) return o;
    }
    return null;
  }
}

/// 外部修饰。
enum Ornament {
  none,
  flagella,
  cilia,
  spikes,
  shell,
  antenna,
  ring;

  static Ornament? tryParse(String raw) {
    for (final Ornament o in Ornament.values) {
      if (o.name == raw) return o;
    }
    return null;
  }
}

/// 动效（对应 UI 规格 §2 的 motion 与 §8 的五种动效白名单）。
enum PortraitMotion {
  drift,
  pulse,
  swim,
  rotate,
  static;

  static PortraitMotion? tryParse(String raw) {
    for (final PortraitMotion m in PortraitMotion.values) {
      if (m.name == raw) return m;
    }
    return null;
  }
}

/// 一个图元的全部视觉参数。所有字段来自内容 JSON，代码不得再写死颜色。
class PortraitVisual {
  const PortraitVisual({
    required this.form,
    required this.palette,
    required this.organs,
    required this.ornament,
    required this.size,
    required this.motion,
  });

  final PortraitForm form;

  /// ARGB 整数列表，2–3 项。
  final List<int> palette;
  final List<OrganKind> organs;
  final Ornament ornament;

  /// 0.6–1.4 的缩放系数。
  final double size;
  final PortraitMotion motion;

  static const double minSize = 0.6;
  static const double maxSize = 1.4;

  /// v1.3「宏观 + 微观双尺度」：把任意宏观形态「细胞化」为一个单细胞。
  ///
  /// 游戏物种走进化树：时代 1 是单细胞（blob/coccus），到时代 4+ 已变成
  /// 鱼、珊瑚、三叶虫等多细胞生物。用户放大想看的「细胞膜 → 细胞质 → 细胞器」
  /// 只在单细胞时代成立。所以放大到微观尺度时，把 form 临时换成细胞形态
  /// （coccus 球状），但**保留原物种的配色与细胞器** —— 这样一条鱼放大后
  /// 会「浮现出组成它的细胞」，构造逻辑就通了。
  ///
  /// 已经是细胞形态的（blob/coccus/bacillus/spiral）不换，避免时代 1 的
  /// 单细胞反而被改成统一球状、丢失原有的形态辨识度。
  PortraitVisual cellified() {
    // v1.11：细胞化只去掉宏观装饰（鳍、触手），**保留原 form 的剪影**。
    // 旧实现把所有非细胞形态一律换成 coccus，导致放大后物种都变成一样的圆球，
    // 玩家反馈「现在看起来什么都一样，缺乏乐趣」。保留剪影 + 高 LOD 细胞器，
    // 才能既看出「膜包细胞质」，又分辨出鱼/珊瑚/三叶虫各自的形状。
    if (ornament == Ornament.none) return this;
    return PortraitVisual(
      form: form,
      palette: palette,
      organs: organs,
      ornament: Ornament.none,
      size: size,
      motion: motion,
    );
  }

  /// 从内容行解析。字段非法时抛 [ContentException]，带文件与行号。
  factory PortraitVisual.fromRow(LocatedRow row) {
    final Map<String, dynamic> map = row.requireMap('visual');

    final Object? rawForm = map['form'];
    if (rawForm is! String) {
      throw ContentException(row.file, 'visual.form 缺失或不是字符串', line: row.line);
    }
    final PortraitForm? form = PortraitForm.tryParse(rawForm);
    if (form == null) {
      throw ContentException(
        row.file,
        'visual.form "$rawForm" 不在枚举内（合法值：'
            '${PortraitForm.values.map((PortraitForm f) => f.name).join('/')}）',
        line: row.line,
      );
    }

    final Object? rawPalette = map['palette'];
    if (rawPalette is! List || rawPalette.length < 2 || rawPalette.length > 3) {
      throw ContentException(
        row.file,
        'visual.palette 必须是 2–3 项的十六进制色数组',
        line: row.line,
      );
    }
    final List<int> palette = <int>[];
    for (final Object? c in rawPalette) {
      if (c is! String || !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(c)) {
        throw ContentException(
          row.file,
          'visual.palette 含非法色值 "$c"（要求 #RRGGBB）',
          line: row.line,
        );
      }
      palette.add(0xFF000000 | int.parse(c.substring(1), radix: 16));
    }

    final Object? rawOrgans = map['organs'];
    final List<OrganKind> organs = <OrganKind>[];
    if (rawOrgans != null) {
      if (rawOrgans is! List) {
        throw ContentException(row.file, 'visual.organs 应为数组', line: row.line);
      }
      if (rawOrgans.length > 3) {
        throw ContentException(
          row.file,
          'visual.organs 最多 3 项，实际 ${rawOrgans.length}',
          line: row.line,
        );
      }
      for (final Object? o in rawOrgans) {
        final OrganKind? kind = o is String ? OrganKind.tryParse(o) : null;
        if (kind == null) {
          throw ContentException(
            row.file,
            'visual.organs 含非法项 "$o"（合法值：'
                '${OrganKind.values.map((OrganKind k) => k.name).join('/')}）',
            line: row.line,
          );
        }
        organs.add(kind);
      }
    }

    final Object? rawOrnament = map['ornament'] ?? 'none';
    final Ornament? ornament =
        rawOrnament is String ? Ornament.tryParse(rawOrnament) : null;
    if (ornament == null) {
      throw ContentException(
        row.file,
        'visual.ornament "$rawOrnament" 不在枚举内',
        line: row.line,
      );
    }

    final Object? rawMotion = map['motion'] ?? 'pulse';
    final PortraitMotion? motion =
        rawMotion is String ? PortraitMotion.tryParse(rawMotion) : null;
    if (motion == null) {
      throw ContentException(
        row.file,
        'visual.motion "$rawMotion" 不在枚举内',
        line: row.line,
      );
    }

    final Object? rawSize = map['size'] ?? 1.0;
    if (rawSize is! num) {
      throw ContentException(row.file, 'visual.size 应为数值', line: row.line);
    }
    final double size = rawSize.toDouble();
    if (size < minSize || size > maxSize) {
      throw ContentException(
        row.file,
        'visual.size $size 超出 [$minSize, $maxSize]',
        line: row.line,
      );
    }

    return PortraitVisual(
      form: form,
      palette: List<int>.unmodifiable(palette),
      organs: List<OrganKind>.unmodifiable(organs),
      ornament: ornament,
      size: size,
      motion: motion,
    );
  }

  /// 内容表里的最小视觉默认值（仅在字段缺省时由调用方决定是否使用）。
  static const PortraitVisual fallback = PortraitVisual(
    form: PortraitForm.blob,
    palette: <int>[0xFF46C2B0, 0xFF1B242D],
    organs: <OrganKind>[],
    ornament: Ornament.none,
    size: 1.0,
    motion: PortraitMotion.pulse,
  );
}

/// 由内容 id 生成稳定种子（FNV-1a 32 位）。
///
/// 不能用 `String.hashCode`：Dart 未承诺跨版本/跨平台一致，
/// 一旦变化会导致同一节点在不同构建里长相不同，违反「禁止每帧重新随机」的初衷。
int seedFromId(String id) {
  int hash = 0x811C9DC5;
  for (int i = 0; i < id.length; i++) {
    hash ^= id.codeUnitAt(i) & 0xFF;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return hash;
}
