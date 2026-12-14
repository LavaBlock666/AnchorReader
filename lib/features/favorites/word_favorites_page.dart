import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';
import '../../core/widgets/app_segmented_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../data/repositories/note_repository.dart';
import '../../data/repositories/word_favorites_repository.dart';
import '../../data/services/dictionary_service.dart';
import '../../domain/glossary/glossary_term.dart';
import 'unified_notes_view.dart';
import 'word_detail_page.dart';
import 'word_note_page.dart';

class WordFavoritesPage extends ConsumerStatefulWidget {
  const WordFavoritesPage({
    super.key,
    required this.repository,
    this.bookId,
    this.dictionaryService,
    this.glossaryRepository,
    this.noteRepository,
    this.embedded = false,
  });

  final WordFavoritesRepository repository;
  final String? bookId;
  final DictionaryService? dictionaryService;
  final GlossaryRepository? glossaryRepository;
  final NoteRepository? noteRepository;
  final bool embedded;

  @override
  ConsumerState<WordFavoritesPage> createState() => _WordFavoritesPageState();
}

class _WordFavoritesPageState extends ConsumerState<WordFavoritesPage> {
  int _section = 0; // 0: 已收藏内容, 1: 全部笔记
  String _query = '';
  Map<String, GlossaryTerm> _terms = {};
  Set<String> _loadedWords = {};
  bool _loadingInfo = false;

  @override
  void initState() {
    super.initState();
    _loadInfoFromRepo();
  }

  Future<void> _loadInfoFromRepo() async {
    final rows = await widget.repository.list(bookId: widget.bookId);
    await _loadInfo(rows);
  }

  bool _termMatches(GlossaryTerm term, String word) {
    if (term.caseSensitive) {
      return term.source == word || term.sourceAliases.contains(word);
    }
    final lower = word.toLowerCase();
    return term.source.toLowerCase() == lower ||
        term.sourceAliases.any((alias) => alias.toLowerCase() == lower);
  }

  Future<void> _loadInfo(List<WordFavoriteRow> rows) async {
    if (_loadingInfo) return;
    _loadingInfo = true;
    try {
      final terms = <String, GlossaryTerm>{};
      final repository = widget.glossaryRepository;
      final bookId = widget.bookId;
      if (repository != null && bookId != null) {
        final list = await repository.termsForBook(bookId);
        for (final term in list) {
          if (term.active) terms[term.id] = term;
        }
      }
      final byWord = <String, GlossaryTerm>{};
      for (final row in rows) {
        for (final term in terms.values) {
          if (_termMatches(term, row.word)) {
            byWord[row.word] = term;
            break;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _terms = byWord;
        _loadedWords = rows.map((row) => row.word).toSet();
      });
    } finally {
      _loadingInfo = false;
    }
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
      );
      updated++;
    }
    await _loadInfo(rows);
    if (!mounted) return;
    showAppToast(context, '已更新 $updated 个词条（未查到的保留原释义）');
  }

  String _subtitleFor(WordFavoriteRow row) {
    final term = _terms[row.word];
    if (term != null && term.target.trim().isNotEmpty) {
      return term.target;
    }
    final lines = row.translation
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return lines.isEmpty ? '' : lines.first;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: widget.embedded
          ? null
          : AppBar(
              title: const Text('学习笔记'),
              actions: [
                if (_section == 0)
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
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: SizedBox(
              width: double.infinity,
              child: AppSegmentedButton<int>(
                segments: const [
                  ButtonSegment<int>(
                    value: 0,
                    icon: Icon(Icons.bookmark_outline, size: 18),
                    label: Text('已收藏内容'),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    icon: Icon(Icons.edit_note_rounded, size: 18),
                    label: Text('全部笔记'),
                  ),
                ],
                selected: {_section},
                onSelectionChanged: (values) =>
                    setState(() => _section = values.first),
              ),
            ),
          ),
          Expanded(
            child: _section == 1
                ? UnifiedNotesView(
                    noteRepository: widget.noteRepository,
                    bookId: widget.bookId,
                  )
                : Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Row(
                          children: [
                            Expanded(
                              child: TextField(
                                decoration: const InputDecoration(
                                  isDense: true,
                                  prefixIcon: Icon(Icons.search),
                                  hintText: '搜索已收藏内容',
                                  border: OutlineInputBorder(),
                                ),
                                onChanged: (value) => setState(
                                  () => _query = value.trim().toLowerCase(),
                                ),
                              ),
                            ),
                            if (widget.embedded) ...[
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: '刷新释义',
                                icon: const Icon(Icons.refresh),
                                onPressed: _refreshMeanings,
                              ),
                            ],
                          ],
                        ),
                      ),
                      Expanded(
                        child: StreamBuilder<List<WordFavoriteRow>>(
                          stream: widget.repository.watch(),
                          builder: (context, snapshot) {
                            if (!snapshot.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }
                            final allItems = snapshot.data!;
                            final words =
                                allItems.map((row) => row.word).toSet();
                            if (words.isNotEmpty &&
                                !_loadedWords.containsAll(words) &&
                                !_loadingInfo) {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (mounted) _loadInfo(allItems);
                              });
                            }
                            final items = allItems
                                .where(
                                  (row) =>
                                      _query.isEmpty ||
                                      row.word.toLowerCase().contains(_query),
                                )
                                .toList();
                            if (items.isEmpty) {
                              return Center(
                                child: Text(
                                  _query.isEmpty ? '还没有收藏的内容' : '没有匹配的内容',
                                  style: theme.textTheme.bodyMedium,
                                ),
                              );
                            }
                            return ListView.separated(
                              keyboardDismissBehavior:
                                  ScrollViewKeyboardDismissBehavior.onDrag,
                              itemCount: items.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, index) {
                                final row = items[index];
                                return ListTile(
                                  title: Row(
                                    children: [
                                      Flexible(
                                        child: _FadingOverflowText(
                                          text: row.word,
                                          style: theme.textTheme.titleMedium,
                                        ),
                                      ),
                                      if (row.phonetic.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Flexible(
                                          flex: 0,
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 140,
                                            ),
                                            child: _FadingOverflowText(
                                              text: '/${row.phonetic}/',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                color: theme.colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  onTap: () {
                                    final service = widget.dictionaryService;
                                    final glossary = widget.glossaryRepository;
                                    if (service == null || glossary == null) {
                                      return;
                                    }
                                    Navigator.of(context).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => WordDetailPage(
                                          word: row.word,
                                          bookId: widget.bookId,
                                          dictionaryService: service,
                                          glossaryRepository: glossary,
                                          favoritesRepository:
                                              widget.repository,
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
                                          GlossaryTerm? term;
                                          final glossary =
                                              widget.glossaryRepository;
                                          final bookId = widget.bookId;
                                          if (glossary != null &&
                                              bookId != null) {
                                            term = await glossary
                                                .findMatchingTermForBook(
                                              bookId,
                                              row.word,
                                              includeInactive: false,
                                            );
                                          }
                                          final note = term != null
                                              ? term.note
                                              : await widget.repository
                                                  .getNote(row.word);
                                          if (!context.mounted) return;
                                          final result =
                                              await Navigator.of(context)
                                                  .push<String>(
                                            MaterialPageRoute<String>(
                                              builder: (_) => WordNotePage(
                                                word: row.word,
                                                initialNote: note,
                                              ),
                                            ),
                                          );
                                          if (result == null) return;
                                          if (term != null) {
                                            await glossary!.updateNoteForWord(
                                              bookId!,
                                              term.source,
                                              result,
                                            );
                                          } else {
                                            await widget.repository
                                                .setNote(row.word, result);
                                          }
                                        },
                                      ),
                                      IconButton(
                                        tooltip: '删除',
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: () async {
                                          await widget.repository
                                              .remove(row.id);
                                          await widget.repository
                                              .onFavoriteRemoved(row.word);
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
          ),
        ],
      ),
    );
  }
}

/// 单行文本超出可用宽度时，在右侧平缓渐变淡出而非溢出或突兀截断。
class _FadingOverflowText extends StatelessWidget {
  const _FadingOverflowText({
    required this.text,
    this.style,
  });

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || maxWidth <= 0) {
          return Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: effectiveStyle,
          );
        }
        final painter = TextPainter(
          text: TextSpan(text: text, style: effectiveStyle),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        final double measuredWidth;
        try {
          painter.layout();
          measuredWidth = painter.width;
        } finally {
          painter.dispose();
        }
        if (measuredWidth <= maxWidth) {
          return Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: effectiveStyle,
          );
        }
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Colors.white,
              Colors.white,
              Colors.transparent,
            ],
            stops: [0.0, 0.78, 1.0],
          ).createShader(bounds),
          child: ClipRect(
            child: Text(
              text,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: effectiveStyle,
            ),
          ),
        );
      },
    );
  }
}
