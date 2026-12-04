/// 存档读写：版本化 JSON + 原子替换 + 损坏回退（F9）。
///
/// 落盘策略（顺序固定）：
///   1. 写 `save_v1.json.tmp`
///   2. 读回校验（能解析成 SaveV1）
///   3. 把现有 `save_v1.json` 改名成 `save_v1.json.bak`
///   4. 把 tmp 改名成 `save_v1.json`
/// 任一步失败都保留旧档，绝不出现「文件写了一半、进度归零」。
///
/// 加载策略：主档解析失败 → 回退 .bak → 都失败则返回空档并标记 recovered，
/// 由 UI 明确告知玩家，不静默清空（F9）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:sim_core/sim_core.dart';

import '../l10n/l10n.dart';

/// 一次加载的结果。
class LoadResult {
  const LoadResult({this.save, required this.recovered, this.error});

  /// null 表示全新开局。
  final SaveV1? save;

  /// true 表示主档损坏、已回退到备份档或空档。
  final bool recovered;

  /// 回退时的原因，供 UI 显示。
  final String? error;
}

class SaveStore {
  SaveStore(this.dir);

  final Directory dir;

  static const String fileName = 'save_v1.json';

  /// 解析存档目录。**不依赖任何插件**，只用环境变量 + 平台约定：
  ///   Windows : %APPDATA%\dev.cloudywong\cellsim
  ///   Linux   : $XDG_DATA_HOME/cellsim 或 ~/.local/share/cellsim
  ///   macOS   : ~/Library/Application Support/cellsim
  ///   Android : 由 systemTemp（即 /data/user/0/包名/cache）反推 app 私有 files 目录
  /// 解析不到可写目录时返回 null，调用方退化为「本次会话不落盘」，游戏仍可玩。
  static SaveStore? openSync() {
    final Directory? dir = _resolveDir();
    if (dir == null) return null;
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
    } catch (_) {
      return null;
    }
    return SaveStore(dir);
  }

  static Directory? _resolveDir() {
    final Map<String, String> env = Platform.environment;
    try {
      if (Platform.isWindows) {
        final String? appData = env['APPDATA'] ?? env['LOCALAPPDATA'];
        if (appData == null || appData.isEmpty) return null;
        return Directory(
            '$appData${Platform.pathSeparator}dev.cloudywong${Platform.pathSeparator}cellsim');
      }
      if (Platform.isAndroid) {
        // systemTemp 在 Android 上是 /data/user/0/<pkg>/cache，其父目录即 app 私有根
        final Directory appRoot = Directory(Directory.systemTemp.path).parent;
        return Directory('${appRoot.path}${Platform.pathSeparator}files');
      }
      final String home = env['HOME'] ?? '';
      if (Platform.isMacOS) {
        if (home.isEmpty) return null;
        return Directory('$home/Library/Application Support/cellsim');
      }
      final String? xdg = env['XDG_DATA_HOME'];
      if (xdg != null && xdg.isNotEmpty) {
        return Directory('$xdg/cellsim');
      }
      if (home.isEmpty) return null;
      return Directory('$home/.local/share/cellsim');
    } catch (_) {
      return null;
    }
  }

  // ---- v1.11 多存档槽位 -------------------------------------------------
  // 每个槽位是一个子目录 slot_N，里面仍是标准的 save_v1.json(+.bak)。
  // 现有单档自动迁移为 slot_1，老玩家进度不丢。

  static const String slotsDirName = 'slots';
  static const String activeSlotFileName = 'active_slot.txt';

  Directory get _slotsRoot =>
      Directory('${dir.path}${Platform.pathSeparator}$slotsDirName');

  /// 列出所有槽位号（升序）。空列表表示尚未迁移。
  static List<int> listSlots(SaveStore store) {
    final Directory root = store._slotsRoot;
    if (!root.existsSync()) return <int>[];
    final List<int> out = <int>[];
    for (final FileSystemEntity e in root.listSync()) {
      final String name = e.path.split(Platform.pathSeparator).last;
      if (name.startsWith('slot_')) {
        final int? n = int.tryParse(name.substring(5));
        if (n != null) out.add(n);
      }
    }
    out.sort();
    return out;
  }

  /// 当前激活的槽位号（默认 1）。
  static int activeSlot(SaveStore store) {
    final File f = File(
      '${store.dir.path}${Platform.pathSeparator}$activeSlotFileName',
    );
    if (!f.existsSync()) return 1;
    final int? n = int.tryParse(f.readAsStringSync().trim());
    return n ?? 1;
  }

  static void setActiveSlot(SaveStore store, int slot) {
    final File f = File(
      '${store.dir.path}${Platform.pathSeparator}$activeSlotFileName',
    );
    f.writeAsStringSync('$slot');
  }

  /// 取某个槽位的 store（指向 slot_N 子目录）。
  static SaveStore forSlot(SaveStore root, int slot) =>
      SaveStore(Directory(
        '${root._slotsRoot.path}${Platform.pathSeparator}slot_$slot',
      ));

  /// 把现有根目录的单档迁移为 slot_1（若 slots 目录尚不存在）。
  /// 迁移后调用方应改用 [forSlot] 读写。返回是否发生了迁移。
  static bool migrateLegacy(SaveStore root) {
    if (root._slotsRoot.existsSync()) return false;
    final SaveStore s1 = forSlot(root, 1);
    if (!s1.dir.existsSync()) s1.dir.createSync(recursive: true);
    final File legacy = root._main;
    if (legacy.existsSync()) {
      final File target =
          File('${s1.dir.path}${Platform.pathSeparator}$fileName');
      if (!target.existsSync()) legacy.copySync(target.path);
    }
    final File legacyBak = root._bak;
    if (legacyBak.existsSync()) {
      final File target =
          File('${s1.dir.path}${Platform.pathSeparator}$fileName.bak');
      if (!target.existsSync()) legacyBak.copySync(target.path);
    }
    return true;
  }

  /// 新建一个空槽位，返回槽位号。
  static int createSlot(SaveStore root) {
    final List<int> slots = listSlots(root);
    final int next = slots.isEmpty ? 1 : slots.last + 1;
    final SaveStore s = forSlot(root, next);
    if (!s.dir.existsSync()) s.dir.createSync(recursive: true);
    return next;
  }

  /// 删除一个槽位（至少保留一个）。
  static bool deleteSlot(SaveStore root, int slot) {
    final List<int> slots = listSlots(root);
    if (slots.length <= 1 || !slots.contains(slot)) return false;
    final SaveStore s = forSlot(root, slot);
    try {
      s.dir.deleteSync(recursive: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  File get _main => File('${dir.path}${Platform.pathSeparator}$fileName');
  File get _tmp => File('${dir.path}${Platform.pathSeparator}$fileName.tmp');
  File get _bak => File('${dir.path}${Platform.pathSeparator}$fileName.bak');

  String get path => _main.path;

  /// 加载。没有存档时返回 [LoadResult] 且 save == null。
  LoadResult load() {
    if (!_main.existsSync() && !_bak.existsSync()) {
      return const LoadResult(recovered: false);
    }
    final SaveV1? main = _tryParse(_main);
    if (main != null) return LoadResult(save: main, recovered: false);

    final SaveV1? bak = _tryParse(_bak);
    if (bak != null) {
      return LoadResult(save: bak, recovered: true, error: tr('主存档损坏，已回退到上一份可用档'));
    }
    return LoadResult(
      save: null,
      recovered: true,
      error: tr('存档与备份都无法解析，已按新开局处理（旧文件保留未删）'),
    );
  }

  SaveV1? _tryParse(File f) {
    if (!f.existsSync()) return null;
    try {
      final Object? json = jsonDecode(f.readAsStringSync());
      if (json is! Map<String, dynamic>) return null;
      return SaveV1.fromJson(json, file: f.path);
    } catch (_) {
      return null;
    }
  }

  /// 原子写入。成功返回 true。
  bool save(SaveV1 save) {
    final String text = const JsonEncoder.withIndent('  ')
        .convert(save.toJson());
    try {
      _tmp.writeAsStringSync(text, flush: true);
      // 读回校验：能解析才算写完，否则放弃本次写入
      final Object? check = jsonDecode(_tmp.readAsStringSync());
      if (check is! Map<String, dynamic>) return false;
      SaveV1.fromJson(check, file: _tmp.path);

      if (_main.existsSync()) {
        if (_bak.existsSync()) _bak.deleteSync();
        _main.renameSync(_bak.path);
      }
      _tmp.renameSync(_main.path);
      return true;
    } catch (_) {
      if (_tmp.existsSync()) {
        try {
          _tmp.deleteSync();
        } catch (_) {}
      }
      return false;
    }
  }

  /// 导出为可粘贴的文本（U6 往返用）。
  String exportText(SaveV1 save) =>
      const JsonEncoder.withIndent('  ').convert(save.toJson());

  /// 从文本导入；解析失败抛 [ContentException]。
  SaveV1 importText(String text) {
    final Object? json = jsonDecode(text);
    if (json is! Map<String, dynamic>) {
      throw ContentException('clipboard', tr('导入内容不是 JSON 对象'));
    }
    return SaveV1.fromJson(json, file: 'clipboard');
  }

  /// 删除全部存档（手动重置用；保留 .bak 供人工找回）。
  void clear() {
    if (_main.existsSync()) _main.deleteSync();
    if (_tmp.existsSync()) _tmp.deleteSync();
  }
}
