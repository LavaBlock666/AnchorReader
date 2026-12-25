import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/db/app_database.dart';
import '../../../domain/reader/typography/font_config.dart';
import '../../../domain/reader/typography/reader_preferences.dart';
import '../../../domain/reader/translation/translation_typography.dart';
import '../../../domain/reader/typography/typography_settings.dart';

/// 管理用户手动导入的 `.ttf` / `.otf` / `.ttc` 字体文件，并在应用启动与导入时
/// 通过 Flutter [FontLoader] 动态注册到渲染引擎。
class CustomFontService {
  CustomFontService(
    this._db, {
    Future<Directory> Function()? documentsDirProvider,
    Future<void> Function(String familyName, Uint8List bytes)? fontRegistrar,
  }) : _documentsDirProvider =
           documentsDirProvider ?? getApplicationDocumentsDirectory,
       _fontRegistrar = fontRegistrar ?? _defaultFontRegistrar;

  final AppDatabase _db;
  final Future<Directory> Function() _documentsDirProvider;
  final Future<void> Function(String familyName, Uint8List bytes)
      _fontRegistrar;
  static const _uuid = Uuid();
  static final Set<String> _loadedFamilies = <String>{};

  static Future<void> _defaultFontRegistrar(
    String familyName,
    Uint8List bytes,
  ) async {
    final loader = FontLoader(familyName);
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  /// 校验是否为合法的 TTF / OTF / TTC 二进制魔数。
  static bool hasValidFontSignature(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final b0 = bytes[0];
    final b1 = bytes[1];
    final b2 = bytes[2];
    final b3 = bytes[3];
    // TrueType (`00 01 00 00`) or Apple (`true`)
    if (b0 == 0x00 && b1 == 0x01 && b2 == 0x00 && b3 == 0x00) return true;
    if (b0 == 0x74 && b1 == 0x72 && b2 == 0x75 && b3 == 0x65) return true;
    // OpenType CFF (`OTTO`)
    if (b0 == 0x4F && b1 == 0x54 && b2 == 0x54 && b3 == 0x4F) return true;
    // TrueType Collection (`ttcf`)
    if (b0 == 0x74 && b1 == 0x74 && b2 == 0x63 && b3 == 0x66) return true;
    return false;
  }

  static String deriveDisplayName(String fileName) {
    final base = p.basenameWithoutExtension(fileName).trim();
    if (base.isEmpty) return '自定义字体';
    return base.replaceAll('_', ' ');
  }

  Future<Directory> _fontsDir() async {
    final docs = await _documentsDirProvider();
    final dir = Directory(p.join(docs.path, 'fonts'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<List<CustomFontEntry>> listCustomFonts() async {
    final raw = await _db.setting(ReaderPreferences.customFontsKey);
    return CustomFontEntry.decodeList(raw);
  }

  /// 启动时将已持久化且存在的本地字体全部注册进 Flutter。
  Future<void> loadAllRegisteredFonts() async {
    final entries = await listCustomFonts();
    if (entries.isEmpty) return;
    final dir = await _fontsDir();
    for (final entry in entries) {
      if (_loadedFamilies.contains(entry.familyName)) continue;
      final file = File(p.join(dir.path, entry.fileName));
      if (!await file.exists()) continue;
      try {
        final bytes = await file.readAsBytes();
        if (!hasValidFontSignature(bytes)) continue;
        await _fontRegistrar(entry.familyName, bytes);
        _loadedFamilies.add(entry.familyName);
      } catch (_) {
        // Skip broken or unreadable font files without blocking startup.
      }
    }
  }

  static const int maxFontBytes = 64 * 1024 * 1024;

  /// 校验并导入本地字体字节，持久保存后立刻完成运行时注册。
  Future<CustomFontEntry> importFontBytes({
    required String originalFileName,
    required Uint8List bytes,
    String? customDisplayName,
  }) async {
    if (bytes.length > maxFontBytes) {
      throw const FormatException('字体文件超过 64 MB 大小上限');
    }
    if (!hasValidFontSignature(bytes)) {
      throw const FormatException('所选文件不是有效的 TTF / OTF 字体文件');
    }
    var ext = p.extension(originalFileName).toLowerCase();
    if (ext != '.ttf' && ext != '.otf' && ext != '.ttc') {
      ext = '.ttf';
    }
    final id = _uuid.v4().replaceAll('-', '').substring(0, 12);
    final storedFileName = '$id$ext';
    final familyName = 'AnchorCustomFont_$id';
    final displayName = (customDisplayName != null &&
            customDisplayName.trim().isNotEmpty)
        ? customDisplayName.trim()
        : deriveDisplayName(originalFileName);

    final dir = await _fontsDir();
    final destFile = File(p.join(dir.path, storedFileName));
    var registered = false;
    try {
      await destFile.writeAsBytes(bytes, flush: true);
      await _fontRegistrar(familyName, bytes);
      registered = true;
      _loadedFamilies.add(familyName);

      final entry = CustomFontEntry(
        id: id,
        displayName: displayName,
        fileName: storedFileName,
        familyName: familyName,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );
      final existing = await listCustomFonts();
      final updated = <CustomFontEntry>[...existing, entry];
      await _db.setSetting(
        ReaderPreferences.customFontsKey,
        CustomFontEntry.encodeList(updated),
      );
      return entry;
    } catch (_) {
      if (registered) {
        _loadedFamilies.remove(familyName);
      }
      if (await destFile.exists()) {
        try {
          await destFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// 删除已导入字体及其本地副本；若正在被任何层级引用则安全回退。
  Future<void> deleteCustomFont(String id) async {
    final existing = await listCustomFonts();
    CustomFontEntry? target;
    final remaining = <CustomFontEntry>[];
    for (final entry in existing) {
      if (entry.id == id) {
        target = entry;
      } else {
        remaining.add(entry);
      }
    }
    if (target == null) return;

    final dir = await _fontsDir();
    final file = File(p.join(dir.path, target.fileName));
    if (await file.exists()) {
      await file.delete();
    }
    _loadedFamilies.remove(target.familyName);
    await _db.setSetting(
      ReaderPreferences.customFontsKey,
      CustomFontEntry.encodeList(remaining),
    );

    // 若界面/正文/译文字体正指向该已删字体，则同步重置回安全默认值。
    final targetFontId = target.fontId;
    final uiRaw = await _db.setting(ReaderPreferences.uiFontKey);
    if (uiRaw == targetFontId) {
      await _db.setSetting(
        ReaderPreferences.uiFontKey,
        AppFontCatalog.systemId,
      );
    }
    final typoRaw = await _db.setting(ReaderPreferences.typographyKey);
    if (typoRaw != null && typoRaw.isNotEmpty) {
      final parsed = TypographySettings.parse(typoRaw);
      if (parsed.fontId == targetFontId) {
        await _db.setSetting(
          ReaderPreferences.typographyKey,
          parsed.copyWith(fontId: AppFontCatalog.systemId).encode(),
        );
      }
    }
    final trRaw = await _db.setting(ReaderPreferences.translationTypographyKey);
    if (trRaw != null && trRaw.isNotEmpty) {
      final parsed = TranslationTypographyConfig.parse(trRaw);
      if (parsed.fontId == targetFontId) {
        await _db.setSetting(
          ReaderPreferences.translationTypographyKey,
          parsed.copyWith(fontId: AppFontCatalog.followBodyId).encode(),
        );
      }
    }
  }
}
