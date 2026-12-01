import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../data/models/shelf_book.dart';
import '../../data/services/book_import_service.dart';
import '../reader/reader_page.dart';
import '../settings/settings_page.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, this.seedSample = true});

  /// Widget tests pass false so they do not touch path_provider or assets.
  final bool seedSample;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final _importService = BookImportService();
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    if (widget.seedSample) {
      Future<void>.microtask(_seedSample);
    }
  }

  Future<void> _seedSample() async {
    try {
      final books = ref.read(bookRepositoryProvider);
      await books.ensureSampleBook();
      final sample = await books.findSampleBook();
      if (sample != null) {
        await ref.read(glossaryRepositoryProvider).ensureSampleTerms(sample.id);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('内置样书准备失败：$error')),
      );
    }
  }

  Future<void> _importEpub() async {
    setState(() => _importing = true);
    try {
      final picked = await _importService.pickAndCopy();
      if (picked == null) return;
      final book = await ref.read(bookRepositoryProvider).importPicked(picked);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已导入：${book.title}')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入失败：$error')),
      );
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openSample() async {
    final repository = ref.read(bookRepositoryProvider);
    await repository.ensureSampleBook();
    final sample = await repository.findSampleBook();
    if (sample == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('内置样书不可用。')),
      );
      return;
    }
    await ref.read(glossaryRepositoryProvider).ensureSampleTerms(sample.id);
    await _openBook(sample);
  }

  Future<void> _openBook(ShelfBook book) async {
    final repository = ref.read(bookRepositoryProvider);
    await repository.markOpened(book.id);
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(
          book: book,
          repository: repository,
          translationService: ref.read(translationServiceProvider),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final shelf = ref.watch(shelfProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('AnchorReader', style: TextStyle(fontWeight: FontWeight.w800)),
            Text(
              '离线英文小说阅读器',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '设置',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const SettingsPage()),
            ),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: shelf.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('书架读取失败：$error'),
          ),
        ),
        data: (books) => RefreshIndicator(
          onRefresh: _seedSample,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              _IntroCard(
                importing: _importing,
                onImport: _importEpub,
                onOpenSample: _openSample,
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Text('书架', style: Theme.of(context).textTheme.titleLarge),
                  const Spacer(),
                  Text(
                    '${books.length} 本',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (books.isEmpty)
                const _EmptyShelf()
              else
                ...books.map(
                  (book) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _BookTile(
                      book: book,
                      onTap: () => _openBook(book),
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              const _MilestoneCard(),
            ],
          ),
        ),
      ),
    );
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({
    required this.importing,
    required this.onImport,
    required this.onOpenSample,
  });

  final bool importing;
  final VoidCallback onImport;
  final VoidCallback onOpenSample;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: const Color(0xFF2B2118),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '把专有名词留在它该在的地方。',
            style: theme.textTheme.headlineSmall?.copyWith(
              color: const Color(0xFFF6F0E4),
              fontWeight: FontWeight.w700,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'EPUB 原文阅读 · 本地 GGUF 翻译 · 术语选择性注入。'
            'P0.2 已验证模型加载、术语注入与译文缓存。',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: const Color(0xFFF6F0E4).withValues(alpha: 0.72),
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                onPressed: importing ? null : onImport,
                icon: importing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.add_rounded),
                label: Text(importing ? '导入中…' : '导入 EPUB'),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFF6F0E4),
                  foregroundColor: const Color(0xFF2B2118),
                ),
              ),
              OutlinedButton.icon(
                onPressed: onOpenSample,
                icon: const Icon(Icons.menu_book_rounded),
                label: const Text('打开内置样书'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFF6F0E4),
                  side: BorderSide(
                    color: const Color(0xFFF6F0E4).withValues(alpha: 0.35),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({required this.book, required this.onTap});

  final ShelfBook book;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final initial = book.title.trim().isEmpty
        ? '?'
        : book.title.substring(0, 1).toUpperCase();
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 64,
                decoration: BoxDecoration(
                  color: const Color(0xFF8A5A35),
                  borderRadius: BorderRadius.circular(6),
                ),
                alignment: Alignment.center,
                child: Text(
                  initial,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      book.authorLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${book.sizeLabel} · ${book.shortHash}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: book.progress.clamp(0, 1),
                        minHeight: 4,
                        backgroundColor: theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      book.progress > 0
                          ? '阅读进度 ${book.progressLabel}'
                          : '尚未开始',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 20),
                child: Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: const Row(
        children: [
          Icon(Icons.library_books_outlined),
          SizedBox(width: 12),
          Expanded(child: Text('还没有导入书籍。点上方“导入 EPUB”开始。')),
        ],
      ),
    );
  }
}

class _MilestoneCard extends StatelessWidget {
  const _MilestoneCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.check_circle_outline_rounded, size: 20),
                const SizedBox(width: 8),
                Text(
                  'P0.2 验收链路',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 12),
            const _CheckLine('Drift schema v2 迁移保留书架与 CFI'),
            const _CheckLine('类型化术语、本书/全局作用域、错误变体'),
            const _CheckLine('当前页本地翻译，术语注入 ≤ 10 条'),
            const _CheckLine('译文缓存；修改术语后自动失效'),
            const _CheckLine('16GB Redmi K70 真机验证'),
          ],
        ),
      ),
    );
  }
}

class _CheckLine extends StatelessWidget {
  const _CheckLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Icon(Icons.circle, size: 6),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
