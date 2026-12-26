import 'package:material_ui/material_ui.dart';

import '../../data/repositories/glossary_repository.dart';
import '../../data/repositories/word_favorites_repository.dart';
import '../../data/services/dictionary/dictionary_service.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/reader/interaction/lookup_token_rules.dart';
import 'word_note_page.dart';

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
          ? (item.source == word || item.resolvedSourceAliases.contains(word))
          : (item.source.toLowerCase() == word.toLowerCase() ||
              item.resolvedSourceAliases.any(
                (alias) => alias.toLowerCase() == word.toLowerCase(),
              ));
      if (matched) {
        term = item;
        break;
      }
    }
    var note = term != null
        ? await widget.glossaryRepository.getStudyNoteForTerm(term.id)
        : '';
    if (note.trim().isEmpty) {
      note = await widget.favoritesRepository.getNote(
        widget.word,
        bookId: widget.bookId,
      );
    }
    if (!mounted) return;
    setState(() {
      _entry = entry;
      _term = term;
      _note = note;
      _loading = false;
    });
  }

  Future<void> _editNote() async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => WordNotePage(word: widget.word, initialNote: _note),
      ),
    );
    if (result == null || !mounted) return;
    final term = _term;
    if (term != null) {
      await widget.glossaryRepository.updateNoteForWord(
        widget.bookId ?? '',
        term.source,
        result,
      );
    } else {
      await widget.favoritesRepository.setNote(widget.word, result);
    }
    if (!mounted) return;
    setState(() => _note = result);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = _entry;
    final term = _term;
    final children = <Widget>[
      Text(
        widget.word,
        style: theme.textTheme.headlineSmall
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      if ((entry?.phonetic ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            '/${entry!.phonetic}/',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
    ];

    void addSection(String title, List<Widget> body) {
      if (body.isEmpty) return;
      children.add(const Divider(height: 28));
      children.add(Text(title, style: theme.textTheme.titleLarge));
      children.add(const SizedBox(height: 6));
      children.addAll(body);
    }

    if (term != null) {
      addSection('术语库', [
        Text(term.target, style: theme.textTheme.bodyLarge),
        if (term.note.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '备注：${term.note.trim()}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ]);
    }

    final hideDictionaryForCase = term != null &&
        term.caseSensitive &&
        entry != null &&
        term.source != entry.word;

    Widget buildDictLine(String rawLine) {
      final line = rawLine.trim();
      final bodyStyle = theme.textTheme.bodyLarge;
      final posSplit = splitLeadingDictionaryPosTag(line);
      if (posSplit == null) {
        return Text(line, style: bodyStyle);
      }
      return Text.rich(
        TextSpan(
          style: bodyStyle,
          children: [
            TextSpan(
              text: posSplit.posTag,
              style: bodyStyle?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(text: posSplit.rest),
          ],
        ),
      );
    }

    if (!hideDictionaryForCase && (entry?.translation ?? '').isNotEmpty) {
      addSection('汉语释义', [
        for (final line in entry!.translation.split('\n'))
          if (line.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: buildDictLine(line),
            ),
      ]);
    }

    if (!hideDictionaryForCase && (entry?.definition ?? '').isNotEmpty) {
      addSection('英语释义', [
        for (final line in entry!.definition.split('\n'))
          if (line.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: buildDictLine(line),
            ),
      ]);
    }

    addSection('笔记', [
      InkWell(
        onTap: _editNote,
        child: Text(
          _note.trim().isEmpty ? '点击编辑笔记' : _note,
          style: theme.textTheme.bodyLarge?.copyWith(
            color: _note.trim().isEmpty ? theme.colorScheme.primary : null,
          ),
        ),
      ),
    ]);

    return Scaffold(
      appBar: AppBar(title: const SizedBox.shrink()),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: children,
            ),
    );
  }
}
