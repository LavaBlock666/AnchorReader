class TermTypeDef {
  const TermTypeDef({
    required this.key,
    required this.label,
    this.isBuiltIn = false,
  });

  final String key;
  final String label;
  final bool isBuiltIn;
}

const List<TermTypeDef> builtInTermTypes = <TermTypeDef>[
  TermTypeDef(key: 'character', label: '角色名', isBuiltIn: true),
  TermTypeDef(key: 'location', label: '地名', isBuiltIn: true),
  TermTypeDef(key: 'organization', label: '组织', isBuiltIn: true),
  TermTypeDef(key: 'term', label: '专名', isBuiltIn: true),
];

const Map<String, String> builtInAttributeLabels = <String, String>{
  'gender': '性别',
  'species': '种族',
  'nonhuman': '非人类',
  'region': '地区',
  'org_kind': '组织类型',
};

String attributeLabelFor(String key) => builtInAttributeLabels[key] ?? key;

String termTypeLabelFor(String key) {
  for (final type in builtInTermTypes) {
    if (type.key == key) return type.label;
  }
  return key;
}
