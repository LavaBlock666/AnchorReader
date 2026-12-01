import 'package:characters/characters.dart';

enum GlossaryTermType {
  character,
  location,
  organization,
  term;

  static GlossaryTermType fromDb(String value) {
    return GlossaryTermType.values.firstWhere(
      (type) => type.name == value,
      orElse: () => GlossaryTermType.term,
    );
  }

  String get label => switch (this) {
    GlossaryTermType.character => '人名',
    GlossaryTermType.location => '地名',
    GlossaryTermType.organization => '组织',
    GlossaryTermType.term => '专名',
  };
}

class GlossaryTerm {
  const GlossaryTerm({
    required this.id,
    required this.bookId,
    required this.source,
    required this.target,
    required this.type,
    required this.note,
    required this.priority,
    required this.active,
    required this.caseSensitive,
    this.gender,
    this.species,
    this.isNonhuman = false,
    this.region,
    this.orgKind,
    required this.createdAt,
    required this.updatedAt,
    this.variants = const <String>[],
  });

  final String id;
  final String? bookId;
  final String source;
  final String target;
  final GlossaryTermType type;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final String? gender;
  final String? species;
  final bool isNonhuman;
  final String? region;
  final String? orgKind;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> variants;

  bool get isGlobal => bookId == null;

  String get scopeLabel => isGlobal ? '全局' : '本书';

  /// Serialize only attributes that belong to this term's type. Location and
  /// organization lines can never accidentally carry character gender fields.
  String promptLine({int maxChars = 150}) {
    final buffer = StringBuffer('[${type.name}] $source => $target');
    switch (type) {
      case GlossaryTermType.character:
        if (isNonhuman) {
          buffer.write(' | nonhuman=yes');
        } else if (gender != null && gender!.trim().isNotEmpty) {
          buffer.write(' | gender=${gender!.trim()}');
        }
        if (species != null && species!.trim().isNotEmpty) {
          buffer.write(' | species=${species!.trim()}');
        }
        break;
      case GlossaryTermType.location:
        if (region != null && region!.trim().isNotEmpty) {
          buffer.write(' | region=${region!.trim()}');
        }
        break;
      case GlossaryTermType.organization:
        if (orgKind != null && orgKind!.trim().isNotEmpty) {
          buffer.write(' | kind=${orgKind!.trim()}');
        }
        break;
      case GlossaryTermType.term:
        break;
    }
    if (note.trim().isNotEmpty) {
      buffer.write(' | ${note.trim()}');
    }
    final line = buffer.toString();
    if (line.characters.length <= maxChars) return line;
    return line.characters.take(maxChars).toString();
  }

  Map<String, Object?> fingerprintJson() => <String, Object?>{
    'id': id,
    'source': source,
    'target': target,
    'type': type.name,
    'note': note,
    'caseSensitive': caseSensitive,
    'gender': type == GlossaryTermType.character ? gender : null,
    'species': type == GlossaryTermType.character ? species : null,
    'isNonhuman': type == GlossaryTermType.character ? isNonhuman : null,
    'region': type == GlossaryTermType.location ? region : null,
    'orgKind': type == GlossaryTermType.organization ? orgKind : null,
    'updatedAt': updatedAt.toIso8601String(),
    'variants': variants,
  };

  GlossaryTerm copyWith({
    String? source,
    String? target,
    GlossaryTermType? type,
    String? note,
    int? priority,
    bool? active,
    bool? caseSensitive,
    String? gender,
    String? species,
    bool? isNonhuman,
    String? region,
    String? orgKind,
    List<String>? variants,
    DateTime? updatedAt,
  }) {
    return GlossaryTerm(
      id: id,
      bookId: bookId,
      source: source ?? this.source,
      target: target ?? this.target,
      type: type ?? this.type,
      note: note ?? this.note,
      priority: priority ?? this.priority,
      active: active ?? this.active,
      caseSensitive: caseSensitive ?? this.caseSensitive,
      gender: gender ?? this.gender,
      species: species ?? this.species,
      isNonhuman: isNonhuman ?? this.isNonhuman,
      region: region ?? this.region,
      orgKind: orgKind ?? this.orgKind,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      variants: variants ?? this.variants,
    );
  }
}

class GlossaryTermDraft {
  const GlossaryTermDraft({
    required this.source,
    required this.target,
    required this.type,
    required this.scope,
    this.note = '',
    this.priority = 0,
    this.active = true,
    this.caseSensitive = false,
    this.gender,
    this.species,
    this.isNonhuman = false,
    this.region,
    this.orgKind,
    this.variants = const <String>[],
  });

  final String source;
  final String target;
  final GlossaryTermType type;
  final GlossaryScope scope;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final String? gender;
  final String? species;
  final bool isNonhuman;
  final String? region;
  final String? orgKind;
  final List<String> variants;
}

enum GlossaryScope { global, book }
