import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../../domain/reader/interaction/lookup_token_rules.dart';

class LookupTokenRulesStatus {
  const LookupTokenRulesStatus({
    required this.file,
    required this.rules,
    required this.rawJson,
    required this.exists,
    this.parseError,
  });

  final File file;
  final LookupTokenRules rules;
  final String rawJson;
  final bool exists;
  final String? parseError;
}

/// 将查词 token 规则独立持久化为本地 JSON 文件（不写入数据库），
/// Android 端优先放在应用外部目录 `dict/lookup_token_rules.json`，方便文件管理器编辑、导入替换或恢复默认。
class LookupTokenRulesStore {
  LookupTokenRulesStore({
    this.overrideDirectory,
    this.defaultTemplateLoader,
  });

  static const String assetPath = 'assets/dict/lookup_token_rules.json';
  static const String fileName = 'lookup_token_rules.json';

  final Directory? overrideDirectory;
  final Future<String> Function()? defaultTemplateLoader;
  final _controller = StreamController<LookupTokenRulesStatus>.broadcast();

  LookupTokenRules _current = LookupTokenRules.defaults;
  LookupTokenRulesStatus? _lastStatus;
  DateTime? _lastModified;
  int? _lastLength;

  LookupTokenRules get current => _current;

  Stream<LookupTokenRulesStatus> watchStatus() => _controller.stream;

  Future<File> resolveFile() async {
    final override = overrideDirectory;
    if (override != null) {
      await override.create(recursive: true);
      return File('${override.path}/$fileName');
    }
    Directory? baseDir;
    if (Platform.isAndroid) {
      baseDir = await getExternalStorageDirectory();
    }
    baseDir ??= await getApplicationDocumentsDirectory();
    final dictDir = Directory('${baseDir.path}/dict');
    await dictDir.create(recursive: true);
    return File('${dictDir.path}/$fileName');
  }

  Future<String> _loadDefaultRaw() async {
    final loader = defaultTemplateLoader;
    if (loader != null) {
      return loader();
    }
    try {
      return await rootBundle.loadString(assetPath);
    } catch (_) {
      return LookupTokenRules.defaults.toPrettyJson();
    }
  }

  Future<LookupTokenRulesStatus> load({bool forceReload = false}) async {
    final file = await resolveFile();
    if (!await file.exists()) {
      final defaultRaw = await _loadDefaultRaw();
      await file.writeAsString(defaultRaw, flush: true);
    }

    final stat = await file.stat();
    if (!forceReload &&
        _lastStatus != null &&
        _lastModified == stat.modified &&
        _lastLength == stat.size) {
      return _lastStatus!;
    }

    final raw = await file.readAsString();
    return _applyLoaded(file, raw, stat.modified, stat.size);
  }

  Future<LookupTokenRulesStatus> saveRawJson(String raw) async {
    final parsed = LookupTokenRules.parseJson(raw);
    final file = await resolveFile();
    await file.writeAsString(raw, flush: true);
    final stat = await file.stat();
    return _publish(
      LookupTokenRulesStatus(
        file: file,
        rules: parsed,
        rawJson: raw,
        exists: true,
      ),
      modified: stat.modified,
      length: stat.size,
    );
  }

  Future<LookupTokenRulesStatus?> importFromFile() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: '选择查词 Token 规则模板（JSON）',
      type: FileType.any,
    );
    if (picked == null) return null;

    final String raw;
    if (picked.path != null) {
      raw = await File(picked.path!).readAsString();
    } else {
      final bytes = <int>[];
      await for (final chunk in picked.readAsByteStream()) {
        bytes.addAll(chunk);
      }
      raw = utf8.decode(bytes);
    }
    return saveRawJson(raw);
  }

  Future<LookupTokenRulesStatus> resetToDefault() async {
    final defaultRaw = await _loadDefaultRaw();
    return saveRawJson(defaultRaw);
  }

  LookupTokenRulesStatus _applyLoaded(
    File file,
    String raw,
    DateTime modified,
    int size,
  ) {
    try {
      final parsed = LookupTokenRules.parseJson(raw);
      return _publish(
        LookupTokenRulesStatus(
          file: file,
          rules: parsed,
          rawJson: raw,
          exists: true,
        ),
        modified: modified,
        length: size,
      );
    } on FormatException catch (e) {
      return _publish(
        LookupTokenRulesStatus(
          file: file,
          rules: LookupTokenRules.defaults,
          rawJson: raw,
          exists: true,
          parseError: e.message,
        ),
        modified: modified,
        length: size,
      );
    }
  }

  LookupTokenRulesStatus _publish(
    LookupTokenRulesStatus status, {
    required DateTime modified,
    required int length,
  }) {
    _current = status.rules;
    _lastStatus = status;
    _lastModified = modified;
    _lastLength = length;
    if (!_controller.isClosed) {
      _controller.add(status);
    }
    return status;
  }

  void dispose() {
    unawaited(_controller.close());
  }
}
