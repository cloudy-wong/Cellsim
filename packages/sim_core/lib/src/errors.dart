/// 内容错误。所有内容侧异常必须携带**文件名 + 物理行号**，否则校验器无法定位坏行。
library;

/// 内容 / 存档解析与校验失败的统一异常。
class ContentException implements Exception {
  const ContentException(this.file, this.message, {this.line});

  /// 出错文件名（相对项目根，如 `assets/content/generators.json`）。
  final String file;

  /// 物理行号，从 1 计。为 null 表示整文件级错误。
  final int? line;

  /// 人类可读的原因。
  final String message;

  @override
  String toString() => line == null ? '$file: $message' : '$file:$line: $message';
}
