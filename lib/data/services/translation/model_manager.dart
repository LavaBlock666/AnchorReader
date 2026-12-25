import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/db/app_database.dart';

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
    return '${(sizeBytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GiB';
  }
}

class ModelManager {
  ModelManager(this._db);

  final AppDatabase _db;

  static const String modelFileName = 'Hy-MT3-1.8B-Q8_0.gguf';
  static const int minModelBytes = 1000 * 1000 * 1000;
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

  Future<File?> resolveModelFile() async {
    final configured = await _db.setting(_modelPathKey);
    if (configured != null && configured.trim().isNotEmpty) {
      final file = File(configured);
      if (file.existsSync()) return file;
    }

    for (final dir in await _modelDirectories()) {
      final file = File('${dir.path}/$modelFileName');
      if (file.existsSync()) return file;
    }
    return null;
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
      dialogTitle: '选择 Hy-MT3 GGUF 模型',
      type: FileType.any,
    );
    if (picked == null) return null;

    final target = await expectedModelFile();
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
        throw const FormatException('模型文件小于 1GB，可能不是 Hy-MT3 Q8_0。');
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
