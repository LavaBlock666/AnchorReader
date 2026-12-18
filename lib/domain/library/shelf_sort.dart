import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../data/models/shelf_book.dart';

/// Supported bookshelf sort dimensions.
enum ShelfSortField {
  recentRead('recent_read', '最近阅读'),
  addedAt('added_at', '添加时间'),
  title('title', '书名'),
  progress('progress', '阅读进度');

  const ShelfSortField(this.id, this.label);

  final String id;
  final String label;

  /// Default sort direction when switching to this field.
  bool get defaultDescending => switch (this) {
    ShelfSortField.recentRead => true,
    ShelfSortField.addedAt => true,
    ShelfSortField.title => false,
    ShelfSortField.progress => true,
  };

  static ShelfSortField fromId(String? id) {
    for (final value in ShelfSortField.values) {
      if (value.id == id) return value;
    }
    return ShelfSortField.recentRead;
  }
}

@immutable
class ShelfSortConfig {
  const ShelfSortConfig({
    this.field = ShelfSortField.recentRead,
    this.descending = true,
  });

  static const defaults = ShelfSortConfig();
  static const settingKey = 'shelf.sort';

  final ShelfSortField field;
  final bool descending;

  String get shortLabel => '${field.label} ${descending ? '↓' : '↑'}';

  ShelfSortConfig copyWith({
    ShelfSortField? field,
    bool? descending,
  }) {
    return ShelfSortConfig(
      field: field ?? this.field,
      descending: descending ?? this.descending,
    );
  }

  String encode() => jsonEncode(<String, Object?>{
    'field': field.id,
    'descending': descending,
  });

  static ShelfSortConfig decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        final field = ShelfSortField.fromId(map['field'] as String?);
        final desc = map['descending'];
        return ShelfSortConfig(
          field: field,
          descending: desc is bool ? desc : field.defaultDescending,
        );
      }
    } catch (_) {}
    return defaults;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ShelfSortConfig &&
        other.field == field &&
        other.descending == descending;
  }

  @override
  int get hashCode => Object.hash(field, descending);
}

int _compareTitles(String a, String b) {
  final lower = a.trim().toLowerCase().compareTo(b.trim().toLowerCase());
  if (lower != 0) return lower;
  return a.compareTo(b);
}

/// Returns a new list of [books] sorted according to [config].
///
/// For [ShelfSortField.recentRead], unopened books (`lastOpenedAt == null`)
/// always stay after opened books, ordered by `addedAt`.
List<ShelfBook> sortShelfBooks(
  Iterable<ShelfBook> books,
  ShelfSortConfig config,
) {
  final list = books.toList(growable: false);
  final dir = config.descending ? -1 : 1;
  list.sort((a, b) {
    int cmp = 0;
    switch (config.field) {
      case ShelfSortField.recentRead:
        final ao = a.lastOpenedAt;
        final bo = b.lastOpenedAt;
        if (ao != null && bo != null) {
          cmp = ao.compareTo(bo) * dir;
        } else if (ao != null) {
          return -1;
        } else if (bo != null) {
          return 1;
        }
        if (cmp == 0) {
          cmp = a.addedAt.compareTo(b.addedAt) * dir;
        }
        break;
      case ShelfSortField.addedAt:
        cmp = a.addedAt.compareTo(b.addedAt) * dir;
        break;
      case ShelfSortField.title:
        cmp = _compareTitles(a.title, b.title) * dir;
        break;
      case ShelfSortField.progress:
        cmp = a.progress.compareTo(b.progress) * dir;
        if (cmp == 0) {
          final ao = a.lastOpenedAt;
          final bo = b.lastOpenedAt;
          if (ao != null && bo != null) {
            cmp = bo.compareTo(ao);
          } else if (ao != null) {
            cmp = -1;
          } else if (bo != null) {
            cmp = 1;
          }
        }
        break;
    }
    if (cmp != 0) return cmp;
    final titleCmp = _compareTitles(a.title, b.title);
    if (titleCmp != 0) return titleCmp;
    return a.id.compareTo(b.id);
  });
  return list;
}

/// Filters [books] by [selectedTagIds].
///
/// When [selectedTagIds] is empty, all books are returned.
/// When [matchAll] is true (default), a book must carry every selected tag
/// (AND / intersection); otherwise any selected tag matches (OR / union).
List<ShelfBook> filterShelfBooksByTags(
  Iterable<ShelfBook> books,
  Set<String> selectedTagIds, {
  bool matchAll = true,
}) {
  if (selectedTagIds.isEmpty) return books.toList(growable: false);
  return books.where((book) {
    if (book.tags.isEmpty) return false;
    final bookTagIds = {for (final tag in book.tags) tag.id};
    if (matchAll) {
      return selectedTagIds.every(bookTagIds.contains);
    }
    return selectedTagIds.any(bookTagIds.contains);
  }).toList(growable: false);
}
