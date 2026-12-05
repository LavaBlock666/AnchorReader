import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../data/repositories/word_favorites_repository.dart';
import '../../data/services/dictionary_service.dart';
import '../../domain/glossary/glossary_term.dart';
import 'word_detail_page.dart';
import 'word_note_page.dart';

class WordFavoritesPage extends StatefulWidget {
  const WordFavoritesPage({
    super.key,
    required this.repository,
    this.bookId,
    this.dictionaryService,
    this.glossaryRepository,
  });

  final WordFavoritesRepository repository;
  final String? bookId;
  final DictionaryService? dictionaryService;
  final GlossaryRepository? glossaryRepository;

  @override
  State<WordFavoritesPage> createState() => _WordFavoritesPageState();
}

class _WordFavoritesPageState extends State<WordFavoritesPage> {
  String _query = '';
  Map<String, GlossaryTerm> _glossary = {};

  @override
  void initState() {
    super.initState();
    _loadGlossary();
  }

  Future<void> _loadGlossary() async {
    final repository = widget.glossaryRepository;
    final bookId = widget.bookId;
    if (repository == null || bookId == null) return;
    final terms = await repository.termsForBook(bookId);
    if (!mounted) return;
    setState(() {
      _glossary = {
        for (final term in terms)
          if (term.active) term.source.toLowerCase(): term,
      };
    });
  }

  Future<void> _refreshMeanings() async {
    final service = widget.dictionaryService;
    if (service == null) return;
    final rows = await widget.repository.list(bookId: widget.bookId);
    var updated = 0;
    for (final row in rows) {
      final entry = await service.lookup(row.word);
      if (entry == null) continue;
      if (entry.translation.trim().isEmpty) continue;
      await widget.repository.updateMeaning(
        row.word,
        phonetic: entry.phonetic,
        translation: entry.translation,
        bookId: widget.bookId,
      );
      updated++;
    }
    await _loadGlossary();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已更新 $updated 个词条（未查到的保留原释义）')),
    );
  }

  String _subtitleFor(WordFavoriteRow row) {
    final parts = <String>[];
    final dictionary = row.translation
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (dictionary.isNotEmpty) parts.add(dictionary.first);
    final term = _glossary[row.word.toLowerCase()];
    if (term != null) {
      parts.add('术语库：${term.target}');
    }
    return parts.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('生词本'),
        actions: [
          IconButton(
            tooltip: '刷新释义',
            icon: const Icon(Icons.refresh),
            onPressed: _refreshMeanings,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search),
                hintText: '搜索单词',
                border: OutlineInputBorder(),
              ),
              onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
            ),
          ),
          Expanded(
            child: StreamBuilder<List<WordFavoriteRow>>(
              stream: widget.repository.watch(bookId: widget.bookId),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final items = snapshot.data!
                    .where((row) => _query.isEmpty || row.word.contains(_query))
                    .toList();
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      _query.isEmpty ? '还没有收藏的单词' : '没有匹配的单词',
                      style: theme.textTheme.bodyMedium,
                    ),
                  );
                }
                return ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final row = items[index];
                    return ListTile(
                      title: Row(
                        children: [
                          Text(
                            row.word,
                            style: theme.textTheme.titleMedium,
                          ),
                          if (row.phonetic.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              '/${row.phonetic}/',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                      onTap: () {
                        final service = widget.dictionaryService;
                        final glossary = widget.glossaryRepository;
                        if (service == null || glossary == null) return;
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => WordDetailPage(
                              word: row.word,
                              bookId: widget.bookId,
                              dictionaryService: service,
                              glossaryRepository: glossary,
                              favoritesRepository: widget.repository,
                            ),
                          ),
                        );
                      },
                      subtitle: Text(
                        _subtitleFor(row),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '编辑笔记',
                            icon: const Icon(Icons.edit_note),
                            onPressed: () async {
                              final note = await widget.repository.getNote(
                                row.word,
                                bookId: widget.bookId,
                              );
                              if (!context.mounted) return;
                              final result =
                                  await Navigator.of(context).push<String>(
                                MaterialPageRoute<String>(
                                  builder: (_) => WordNotePage(
                                    word: row.word,
                                    initialNote: note,
                                  ),
                                ),
                              );
                              if (result == null) return;
                              await widget.repository.setNote(
                                row.word,
                                result,
                                bookId: widget.bookId,
                              );
                            },
                          ),
                          IconButton(
                            tooltip: '删除',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              await widget.repository.remove(row.id);
                            },
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
