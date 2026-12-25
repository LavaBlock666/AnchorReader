import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/db/app_database.dart';

class AppDataExportResult {
  const AppDataExportResult({
    required this.zipBytes,
    required this.suggestedFileName,
    required this.fileCount,
    required this.totalBytes,
  });

  final Uint8List zipBytes;
  final String suggestedFileName;
  final int fileCount;
  final int totalBytes;
}

class _PackEntry {
  const _PackEntry({
    required this.archivePath,
    required this.filePath,
    required this.sizeBytes,
  });

  final String archivePath;
  final String filePath;
  final int sizeBytes;
}

/// Development-only helper that packages all persisted user data (SQLite DB,
/// imported EPUB copies, covers, overlays, rules, benchmarks) into a single ZIP,
/// automatically excluding `.gguf` LLM weights and disposable caches.
class AppDataExportService {
  AppDataExportService(
    this._db, {
    Future<Directory> Function()? documentsDirProvider,
    Future<Directory> Function()? supportDirProvider,
  }) : _documentsDirProvider =
           documentsDirProvider ?? getApplicationDocumentsDirectory,
       _supportDirProvider = supportDirProvider ?? getApplicationSupportDirectory;

  final AppDatabase _db;
  final Future<Directory> Function() _documentsDirProvider;
  final Future<Directory> Function() _supportDirProvider;

  static const Set<String> _excludedTopDirs = <String>{
    'models',
    'epub_doc_cache',
    'exports',
    'dict',
    'user_dict',
  };

  static bool shouldIncludeRelativePath(String relativePosixPath) {
    final normalized = relativePosixPath.replaceAll('\\', '/').toLowerCase();
    if (normalized.isEmpty) return false;
    final firstSegment = normalized.split('/').first;
    if (_excludedTopDirs.contains(firstSegment)) return false;
    if (normalized.endsWith('.gguf') ||
        normalized.endsWith('.gguf.part') ||
        normalized.endsWith('.gguf.tmp')) {
      return false;
    }
    return true;
  }

  Future<void> _collectDirectory(
    Directory root,
    String archivePrefix,
    List<_PackEntry> out,
    Set<String> seenFilePaths,
  ) async {
    if (!await root.exists()) return;
    final rootPath = root.absolute.path;
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final absPath = entity.absolute.path;
      if (!seenFilePaths.add(absPath)) continue;
      if (!absPath.startsWith(rootPath)) continue;
      var rel = absPath.substring(rootPath.length);
      if (rel.startsWith(Platform.pathSeparator) || rel.startsWith('/')) {
        rel = rel.substring(1);
      }
      final posixRel = rel.replaceAll('\\', '/');
      if (!shouldIncludeRelativePath(posixRel)) continue;
      final size = await entity.length();
      out.add(
        _PackEntry(
          archivePath: '$archivePrefix/$posixRel',
          filePath: absPath,
          sizeBytes: size,
        ),
      );
    }
  }

  Future<AppDataExportResult> buildArchive({DateTime? now}) async {
    try {
      await _db.customStatement('PRAGMA wal_checkpoint(TRUNCATE);');
    } catch (_) {
      // In-memory or non-WAL test DBs ignore WAL checkpoint safely.
    }

    final docsDir = await _documentsDirProvider();
    final supportDir = await _supportDirProvider();
    final entries = <_PackEntry>[];
    final seenPaths = <String>{};

    await _collectDirectory(docsDir, 'documents', entries, seenPaths);
    if (supportDir.absolute.path != docsDir.absolute.path) {
      await _collectDirectory(supportDir, 'support', entries, seenPaths);
    }
    entries.sort((a, b) => a.archivePath.compareTo(b.archivePath));

    final ts = now ?? DateTime.now();
    final fileName = _suggestedName(ts);
    final schemaVersion = _db.schemaVersion;
    final exportedAtIso = ts.toUtc().toIso8601String();
    final totalBytes = entries.fold<int>(0, (sum, e) => sum + e.sizeBytes);

    final serializedSpecs = [
      for (final e in entries)
        <String, Object>{
          'archivePath': e.archivePath,
          'filePath': e.filePath,
          'sizeBytes': e.sizeBytes,
        },
    ];

    final zipBytes = await Isolate.run(() {
      final archive = Archive();
      final manifestJson = const JsonEncoder.withIndent('  ').convert({
        'exportedAt': exportedAtIso,
        'schemaVersion': schemaVersion,
        'fileCount': serializedSpecs.length,
        'totalBytes': totalBytes,
        'files': [
          for (final spec in serializedSpecs)
            {
              'path': spec['archivePath'],
              'sizeBytes': spec['sizeBytes'],
            },
        ],
      });
      final manifestBytes = utf8.encode(manifestJson);
      archive.addFile(
        ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
      );

      for (final spec in serializedSpecs) {
        final file = File(spec['filePath']! as String);
        if (!file.existsSync()) continue;
        final data = file.readAsBytesSync();
        archive.addFile(
          ArchiveFile(spec['archivePath']! as String, data.length, data),
        );
      }

      final encoded = ZipEncoder().encode(archive);
      return Uint8List.fromList(encoded);
    });

    return AppDataExportResult(
      zipBytes: zipBytes,
      suggestedFileName: fileName,
      fileCount: entries.length,
      totalBytes: totalBytes,
    );
  }

  static String _suggestedName(DateTime ts) {
    final y = ts.year.toString().padLeft(4, '0');
    final m = ts.month.toString().padLeft(2, '0');
    final d = ts.day.toString().padLeft(2, '0');
    final hh = ts.hour.toString().padLeft(2, '0');
    final mm = ts.minute.toString().padLeft(2, '0');
    final ss = ts.second.toString().padLeft(2, '0');
    return 'anchor_reader_backup_$y$m${d}_$hh$mm$ss.zip';
  }
}
