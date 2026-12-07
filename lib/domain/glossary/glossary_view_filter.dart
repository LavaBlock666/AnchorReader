import 'glossary_term.dart';

enum GlossarySortOrder {
  updatedDesc('最近更新'),
  sourceAsc('原文 A–Z'),
  typeAsc('按类型');

  const GlossarySortOrder(this.label);

  final String label;
}

enum GlossaryActiveFilter {
  all('全部状态'),
  activeOnly('仅已启用'),
  inactiveOnly('仅已停用');

  const GlossaryActiveFilter(this.label);

  final String label;
}

class GlossaryViewFilter {
  const GlossaryViewFilter({
    this.query = '',
    this.typeKey,
    this.scope,
    this.activeFilter = GlossaryActiveFilter.all,
    this.sortOrder = GlossarySortOrder.updatedDesc,
  });

  final String query;
  final String? typeKey;
  final GlossaryScope? scope;
  final GlossaryActiveFilter activeFilter;
  final GlossarySortOrder sortOrder;

  bool get isActive =>
      query.trim().isNotEmpty ||
      typeKey != null ||
      scope != null ||
      activeFilter != GlossaryActiveFilter.all;

  GlossaryViewFilter copyWith({
    String? query,
    String? typeKey,
    bool clearTypeKey = false,
    GlossaryScope? scope,
    bool clearScope = false,
    GlossaryActiveFilter? activeFilter,
    GlossarySortOrder? sortOrder,
  }) {
    return GlossaryViewFilter(
      query: query ?? this.query,
      typeKey: clearTypeKey ? null : (typeKey ?? this.typeKey),
      scope: clearScope ? null : (scope ?? this.scope),
      activeFilter: activeFilter ?? this.activeFilter,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

/// Pure UI-layer filtering and sorting for [GlossaryTerm] lists.
List<GlossaryTerm> filterAndSortGlossaryTerms(
  List<GlossaryTerm> terms,
  GlossaryViewFilter filter,
) {
  final q = filter.query.trim().toLowerCase();
  final filtered = <GlossaryTerm>[];
  for (final term in terms) {
    if (filter.typeKey != null && term.typeKey != filter.typeKey) continue;
    if (filter.scope != null && term.scope != filter.scope) continue;
    switch (filter.activeFilter) {
      case GlossaryActiveFilter.all:
        break;
      case GlossaryActiveFilter.activeOnly:
        if (!term.active) continue;
      case GlossaryActiveFilter.inactiveOnly:
        if (term.active) continue;
    }
    if (q.isNotEmpty && !_matchesQuery(term, q)) continue;
    filtered.add(term);
  }

  filtered.sort((a, b) {
    switch (filter.sortOrder) {
      case GlossarySortOrder.updatedDesc:
        final cmp = b.updatedAt.compareTo(a.updatedAt);
        if (cmp != 0) return cmp;
        return a.source.toLowerCase().compareTo(b.source.toLowerCase());
      case GlossarySortOrder.sourceAsc:
        final cmp = a.source.toLowerCase().compareTo(b.source.toLowerCase());
        if (cmp != 0) return cmp;
        return b.updatedAt.compareTo(a.updatedAt);
      case GlossarySortOrder.typeAsc:
        final cmp = a.typeLabel.compareTo(b.typeLabel);
        if (cmp != 0) return cmp;
        return a.source.toLowerCase().compareTo(b.source.toLowerCase());
    }
  });

  return filtered;
}

bool _matchesQuery(GlossaryTerm term, String lowerQuery) {
  if (term.source.toLowerCase().contains(lowerQuery)) return true;
  if (term.target.toLowerCase().contains(lowerQuery)) return true;
  if (term.note.toLowerCase().contains(lowerQuery)) return true;
  if (term.typeLabel.toLowerCase().contains(lowerQuery)) return true;
  for (final variant in term.variants) {
    if (variant.toLowerCase().contains(lowerQuery)) return true;
  }
  for (final value in term.attributes.values) {
    if (value.toLowerCase().contains(lowerQuery)) return true;
  }
  return false;
}
