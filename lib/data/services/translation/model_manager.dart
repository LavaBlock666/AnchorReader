import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/db/app_database.dart';
import '../../../domain/translation/model_profile.dart';

class ModelStatus {
  const ModelStatus({
    required this.file,
    required this.exists,
    required this.sizeBytes,
  });

  final File file;
  final bool exists;
  final int sizeBytes;

  String get sizeLabel {
    if (!exists) return '未找到';
    if (sizeBytes < 1024 * 1024 * 1024) {
      return '${(sizeBytes / 1024 / 1024).toStringAsFixed(0)} MiB';
    }
    return '${(sizeBytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GiB';
  }
}

class LocalModelEntry {
  const LocalModelEntry({
    required this.file,
    required this.key,
    required this.sizeBytes,
    required this.isActive,
    required this.detectedFamily,
    required this.isAppManaged,
  });

  final File file;
  final String key;
  final int sizeBytes;
  final bool isActive;
  final ModelFamily detectedFamily;
  final bool isAppManaged;

  String get sizeLabel {
    if (sizeBytes < 1024 * 1024 * 1024) {
      return '${(sizeBytes / 1024 / 1024).toStringAsFixed(0)} MiB';
    }
    return '${(sizeBytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GiB';
  }
}

class ModelManager {
  ModelManager(this._db);

  final AppDatabase _db;

  static const String modelFileName = 'Hy-MT3-1.8B-Q8_0.gguf';
  static const int minModelBytes = 200 * 1024 * 1024;
  static const String _modelPathKey = 'model.path';

  static String modelKeyFromPath(String? path) {
    final trimmed = path?.trim() ?? '';
    if (trimmed.isEmpty) return modelFileName;
    final slash = trimmed.lastIndexOf('/');
    final backslash = trimmed.lastIndexOf('\\');
    final sep = slash > backslash ? slash : backslash;
    final base = sep >= 0 ? trimmed.substring(sep + 1).trim() : trimmed;
    return base.isEmpty ? modelFileName : base;
  }

  static String sanitizeModelFileName(String? rawName) {
    final base = p.basename((rawName ?? '').trim());
    var cleaned = base
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
        .trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      cleaned = 'imported_model.gguf';
    }
    if (!cleaned.toLowerCase().endsWith('.gguf')) {
      cleaned = '$cleaned.gguf';
    }
    return cleaned;
  }

  Future<String> activeModelKey() async =>
      modelKeyFromPath((await resolveModelFile())?.path);

  Future<ModelStatus> status() async {
    final file = await resolveModelFile();
    if (file == null) {
      final expected = await expectedModelFile();
      return ModelStatus(file: expected, exists: false, sizeBytes: 0);
    }
    return ModelStatus(
      file: file,
      exists: true,
      sizeBytes: await file.length(),
    );
  }

  /// Resolves the active local GGUF file:
  /// 1. User-configured path (`model.path`) if it still exists;
  /// 2. Default `Hy-MT3-1.8B-Q8_0.gguf` in any model directory;
  /// 3. First valid `*.gguf` file discovered in any model directory.
  Future<File?> resolveModelFile() async {
    final configured = await _db.setting(_modelPathKey);
    if (configured != null && configured.trim().isNotEmpty) {
      final file = File(configured);
      if (file.existsSync()) return file;
    }

    final dirs = await _modelDirectories();
    for (final dir in dirs) {
      final file = File('${dir.path}/$modelFileName');
      if (file.existsSync()) return file;
    }
    for (final dir in dirs) {
      if (!dir.existsSync()) continue;
      final candidates = <File>[];
      for (final entity in dir.listSync()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
          candidates.add(entity);
        }
      }
      if (candidates.isNotEmpty) {
        candidates.sort(
          (a, b) => p.basename(a.path).toLowerCase().compareTo(
                p.basename(b.path).toLowerCase(),
              ),
        );
        return candidates.first;
      }
    }
    return null;
  }

  /// Scans all known model directories and returns all local `.gguf` files,
  /// sorted with the active model first and then alphabetically.
  Future<List<LocalModelEntry>> listModels() async {
    final activeFile = await resolveModelFile();
    final activeNorm = activeFile == null
        ? null
        : p.normalize(activeFile.absolute.path).toLowerCase();
    final dirs = await _modelDirectories();
    final managedDir = dirs.isEmpty
        ? null
        : p.normalize(dirs.first.absolute.path).toLowerCase();

    final seen = <String>{};
    final out = <LocalModelEntry>[];
    for (final dir in dirs) {
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        if (!entity.path.toLowerCase().endsWith('.gguf')) continue;
        final norm = p.normalize(entity.absolute.path).toLowerCase();
        if (!seen.add(norm)) continue;
        int sizeBytes = 0;
        try {
          sizeBytes = await entity.length();
        } catch (_) {}
        final key = modelKeyFromPath(entity.path);
        final parentNorm = p.normalize(entity.parent.absolute.path).toLowerCase();
        out.add(
          LocalModelEntry(
            file: entity,
            key: key,
            sizeBytes: sizeBytes,
            isActive: activeNorm != null && norm == activeNorm,
            detectedFamily: ModelProfile.detectFamilyFromModelKey(key),
            isAppManaged: managedDir != null && parentNorm == managedDir,
          ),
        );
      }
    }
    out.sort((a, b) {
      if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
      return a.key.toLowerCase().compareTo(b.key.toLowerCase());
    });
    return out;
  }

  Future<void> selectModel(File file) async {
    if (!file.existsSync()) {
      throw FileSystemException('模型文件不存在', file.path);
    }
    await _db.setSetting(_modelPathKey, file.path);
  }

  Future<void> deleteModel(File file) async {
    final configured = await _db.setting(_modelPathKey);
    final targetNorm = p.normalize(file.absolute.path).toLowerCase();
    final isConfigured = configured != null &&
        p.normalize(File(configured).absolute.path).toLowerCase() == targetNorm;
    if (file.existsSync()) {
      await file.delete();
    }
    if (isConfigured) {
      await (_db.delete(_db.appSettings)
            ..where((s) => s.key.equals(_modelPathKey)))
          .go();
    }
  }

  Future<File> expectedModelFile() async {
    final directories = await _modelDirectories();
    final directory = directories.first;
    await directory.create(recursive: true);
    return File('${directory.path}/$modelFileName');
  }

  Future<File?> importModel() async {
    // FileType.any is deliberate: some HyperOS/MIUI pickers hide unknown
    // extensions when a custom filter is used.
    final picked = await FilePicker.pickFile(
      dialogTitle: '选择 GGUF 模型',
      type: FileType.any,
    );
    if (picked == null) return null;

    final directories = await _modelDirectories();
    final modelDir = directories.first;
    await modelDir.create(recursive: true);

    final rawName = picked.name.trim().isNotEmpty
        ? picked.name
        : (picked.path == null ? modelFileName : p.basename(picked.path!));
    final safeName = sanitizeModelFileName(rawName);
    final target = File(p.join(modelDir.path, safeName));
    final temp = File('${target.path}.part');
    if (temp.existsSync()) await temp.delete();

    try {
      if (picked.path != null) {
        final source = File(picked.path!);
        await source.copy(temp.path);
      } else {
        final sink = temp.openWrite();
        try {
          await for (final chunk in picked.readAsByteStream()) {
            sink.add(chunk);
          }
        } finally {
          await sink.flush();
          await sink.close();
        }
      }

      final size = await temp.length();
      if (size < minModelBytes) {
        throw const FormatException('模型文件小于 200MB，可能不是有效的本地 GGUF 模型。');
      }
      final header = await _readHeader(temp);
      if (header != 'GGUF') {
        throw const FormatException('模型文件不是 GGUF 格式。');
      }
      if (target.existsSync()) await target.delete();
      await temp.rename(target.path);
    } catch (_) {
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      rethrow;
    }
    await _db.setSetting(_modelPathKey, target.path);
    return target;
  }

  Future<List<Directory>> _modelDirectories() async {
    final result = <Directory>[];
    if (Platform.isAndroid) {
      final external = await getExternalStorageDirectory();
      if (external != null) {
        result.add(Directory('${external.path}/models'));
      }
      // Development side-load path that the app UID can read without SAF.
      result.add(Directory('/data/local/tmp'));
    }
    final docs = await getApplicationDocumentsDirectory();
    result.add(Directory('${docs.path}/models'));
    final support = await getApplicationSupportDirectory();
    result.add(Directory('${support.path}/models'));
    return result;
  }

  Future<String> _readHeader(File file) async {
    final raf = await file.open();
    try {
      final bytes = await raf.read(4);
      return String.fromCharCodes(bytes);
    } finally {
      await raf.close();
    }
  }
}
