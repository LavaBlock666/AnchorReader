import 'package:material_ui/material_ui.dart';

import '../../data/repositories/glossary_repository.dart';
import '../../data/repositories/word_favorites_repository.dart';
import '../../data/services/dictionary_service.dart';
import '../../domain/glossary/glossary_term.dart';

class WordDetailPage extends StatefulWidget {
  const WordDetailPage({
    super.key,
    required this.word,
    required this.bookId,
    required this.dictionaryService,
    required this.glossaryRepository,
    required this.favoritesRepository,
  });

  final String word;
  final String? bookId;
  final DictionaryService dictionaryService;
  final GlossaryRepository glossaryRepository;
  final WordFavoritesRepository favoritesRepository;

  @override
  State<WordDetailPage> createState() => _WordDetailPageState();
}

class _WordDetailPageState extends State<WordDetailPage> {
  DictionaryEntry? _entry;
  GlossaryTerm? _term;
  String _note = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final entry = await widget.dictionaryService.lookup(widget.word);
    final terms = await widget.glossaryRepository.termsForBook(
      widget.bookId ?? '',
    );
    GlossaryTerm? term;
    for (final item in terms) {
      if (!item.active) continue;
      final word = widget.word;
      final matched = item.caseSensitive
          ? (item.source == word || item.variants.contains(word))
          : (item.source.toLowerCase() == word.toLowerCase() ||
              item.variants.any(
                (variant) => variant.toLowerCase() == word.toLowerCase(),
              ));
      if (matched) {
        term = item;
        break;
      }
    }
    final note = await widget.favoritesRepository.getNote(
      widget.word,
      bookId: widget.bookId,
    );
    if (!mounted) return;
    setState(() {
      _entry = entry;
      _term = term;
      _note = note;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.word)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              children: [
                Text(
                  _entry?.word ?? widget.word,
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                if ((_entry?.phonetic ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '/${_entry!.phonetic}/',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                if (_term != null) ...[
                  Text('术语库', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 6),
                  Text(_term!.target, style: theme.textTheme.bodyLarge),
                  if (_term!.note.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _term!.note,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                ],
                if ((_entry?.translation ?? '').isNotEmpty) ...[
                  Text('汉语释义', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 6),
                  for (final line in _entry!.translation.split('\n'))
                    if (line.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(line.trim(), style: theme.textTheme.bodyLarge),
                      ),
                  const SizedBox(height: 16),
                ],
                if ((_entry?.definition ?? '').isNotEmpty) ...[
                  Text('英语释义', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 6),
                  for (final line in _entry!.definition.split('\n'))
                    if (line.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(line.trim(), style: theme.textTheme.bodyLarge),
                      ),
                  const SizedBox(height: 16),
                ],
                Text('笔记', style: theme.textTheme.titleLarge),
                const SizedBox(height: 6),
                Text(
                  _note.trim().isEmpty ? '暂无笔记' : _note,
                  style: theme.textTheme.bodyLarge,
                ),
              ],
            ),
    );
  }
}
