import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Deterministic cache key for one translated block.
///
/// Changing the glossary, prompt template, model file size, or style yields a
/// different key, so edits in any of those dimensions never reuse stale text.
class TranslationCacheKey {
  const TranslationCacheKey._();

  static String build({
    required String bookId,
    required String sourceHash,
    required String glossaryFingerprint,
    required String promptVersion,
    required String modelId,
    required String styleId,
  }) {
    return sha256
        .convert(
          utf8.encode(
            '$bookId|$sourceHash|$glossaryFingerprint|'
            '$promptVersion|$modelId|$styleId',
          ),
        )
        .toString();
  }
}
