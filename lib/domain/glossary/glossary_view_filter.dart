import 'glossary_term.dart';

/// Special filter token matching terms with an empty `groupName`.
const String glossaryUngroupedFilter = '__ungrouped__';

enum GlossarySortOrder {
  updatedDesc('更新时间'),
  sourceAsc('原文'),
  typeAsc('类型');

  const GlossarySortOrder(this.label);

  final String label;

  bool get defaultAscending => this != GlossarySortOrder.updatedDesc;
}

enum GlossaryActiveFilter {
  all('全部状态'),
  activeOnly('仅已启用'),
  inactiveOnly('仅已禁用');

  const GlossaryActiveFilter(this.label);

  final String label;
}

class GlossaryViewFilter {
  const GlossaryViewFilter({
    this.query = '',
    this.typeKey,
    this.scope,
    this.groupName,
    this.mode,
    this.activeFilter = GlossaryActiveFilter.all,
    this.sortOrder = GlossarySortOrder.updatedDesc,
    this.ascending = false,
  });

  final String query;
  final String? typeKey;
  final GlossaryScope? scope;
  final String? groupName;
  final GlossaryTermMode? mode;
  final GlossaryActiveFilter activeFilter;
  final GlossarySortOrder sortOrder;
  final bool ascending;

  int get activeFilterCount {
    var count = 0;
    if (scope != null) count++;
    if (groupName != null) count++;
    if (mode != null) count++;
    if (typeKey != null) count++;
    if (activeFilter != GlossaryActiveFilter.all) count++;
    return count;
  }

  bool get isActive =>
      query.trim().isNotEmpty ||
      typeKey != null ||
      scope != null ||
      groupName != null ||
      mode != null ||
      activeFilter != GlossaryActiveFilter.all;

  GlossaryViewFilter copyWith({
    String? query,
    String? typeKey,
    bool clearTypeKey = false,
    GlossaryScope? scope,
    bool clearScope = false,
    String? groupName,
    bool clearGroupName = false,
    GlossaryTermMode? mode,
    bool clearMode = false,
    GlossaryActiveFilter? activeFilter,
    GlossarySortOrder? sortOrder,
    bool? ascending,
  }) {
    return GlossaryViewFilter(
      query: query ?? this.query,
      typeKey: clearTypeKey ? null : (typeKey ?? this.typeKey),
      scope: clearScope ? null : (scope ?? this.scope),
      groupName: clearGroupName ? null : (groupName ?? this.groupName),
      mode: clearMode ? null : (mode ?? this.mode),
      activeFilter: activeFilter ?? this.activeFilter,
      sortOrder: sortOrder ?? this.sortOrder,
      ascending: ascending ?? this.ascending,
    );
  }
}

/// Pure UI-layer filtering and sorting for [GlossaryTerm] lists.
/// Disabled terms always sort after active terms.
List<GlossaryTerm> filterAndSortGlossaryTerms(
  List<GlossaryTerm> terms,
  GlossaryViewFilter filter,
) {
  final q = filter.query.trim().toLowerCase();
  final filtered = <GlossaryTerm>[];
  for (final term in terms) {
    if (filter.typeKey != null && term.typeKey != filter.typeKey) continue;
    if (filter.scope != null && term.scope != filter.scope) continue;
    if (filter.mode != null && term.mode != filter.mode) continue;
    if (filter.groupName != null) {
      final cleanGroup = term.groupName.trim();
      if (filter.groupName == glossaryUngroupedFilter) {
        if (cleanGroup.isNotEmpty) continue;
      } else if (cleanGroup != filter.groupName) {
        continue;
      }
    }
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
    if (a.active != b.active) {
      return a.active ? -1 : 1;
    }
    final dir = filter.ascending ? 1 : -1;
    int cmp;
    switch (filter.sortOrder) {
      case GlossarySortOrder.updatedDesc:
        cmp = a.updatedAt.compareTo(b.updatedAt) * dir;
        if (cmp != 0) return cmp;
        return a.source.toLowerCase().compareTo(b.source.toLowerCase());
      case GlossarySortOrder.sourceAsc:
        cmp = a.source.toLowerCase().compareTo(b.source.toLowerCase()) * dir;
        if (cmp != 0) return cmp;
        return b.updatedAt.compareTo(a.updatedAt);
      case GlossarySortOrder.typeAsc:
        cmp = a.typeLabel.compareTo(b.typeLabel) * dir;
        if (cmp != 0) return cmp;
        return a.source.toLowerCase().compareTo(b.source.toLowerCase()) * dir;
    }
  });

  return filtered;
}

bool _matchesQuery(GlossaryTerm term, String lowerQuery) {
  if (term.source.toLowerCase().contains(lowerQuery)) return true;
  if (term.target.toLowerCase().contains(lowerQuery)) return true;
  if (term.groupName.toLowerCase().contains(lowerQuery)) return true;
  if (term.note.toLowerCase().contains(lowerQuery)) return true;
  if (term.typeLabel.toLowerCase().contains(lowerQuery)) return true;
  for (final alias in term.sourceAliases) {
    if (alias.toLowerCase().contains(lowerQuery)) return true;
  }
  for (final alias in term.resolvedSourceAliases) {
    if (alias.toLowerCase().contains(lowerQuery)) return true;
  }
  for (final variant in term.variants) {
    if (variant.toLowerCase().contains(lowerQuery)) return true;
  }
  for (final variant in term.resolvedVariants) {
    if (variant.toLowerCase().contains(lowerQuery)) return true;
  }
  for (final value in term.attributes.values) {
    if (value.toLowerCase().contains(lowerQuery)) return true;
  }
  return false;
}
