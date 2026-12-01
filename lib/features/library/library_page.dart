import 'package:material_ui/material_ui.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';

import '../../data/models/imported_book.dart';
import '../../data/services/book_import_service.dart';
import '../reader/reader_page.dart';
import '../settings/settings_page.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final _importService = BookImportService();
  final _books = <ImportedBook>[];
  final _cfiByBook = <String, String>{};
  final _sample = const _SampleBook(
    id: 'sample',
    title: 'AnchorReader P0 Sample',
    assetPath: 'assets/fixtures/anchor_sample.epub',
  );

  bool _importing = false;

  Future<void> _importEpub() async {
    setState(() => _importing = true);
    try {
      final book = await _importService.pickAndImport();
      if (book == null) return;
      setState(() {
        final existing = _books.indexWhere((item) => item.sha256 == book.sha256);
        if (existing >= 0) {
          _books[existing] = book;
        } else {
          _books.insert(0, book);
        }
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已导入：${book.title}')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败：$error')),
        );
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _openSample() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(
          title: _sample.title,
          source: EpubSource.fromAsset(_sample.assetPath),
          initialCfi: _cfiByBook[_sample.id],
          onCfiChanged: (cfi) => _cfiByBook[_sample.id] = cfi,
        ),
      ),
    );
  }

  void _openBook(ImportedBook book) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(
          title: book.title,
          source: book.source,
          initialCfi: _cfiByBook[book.id],
          onCfiChanged: (cfi) => _cfiByBook[book.id] = cfi,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
      body: ListView(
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
                '${_books.length} 本',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (_books.isEmpty)
            const _EmptyShelf()
          else
            ..._books.map(
              (book) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _BookTile(book: book, onTap: () => _openBook(book)),
              ),
            ),
          const SizedBox(height: 24),
          const _MilestoneCard(),
        ],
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
            'P0.0 先验证阅读器、CFI 与模型加载链路。',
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

  final ImportedBook book;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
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
                  book.title.substring(0, 1).toUpperCase(),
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
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${(book.sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB · ${book.shortHash}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded),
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
          style: BorderStyle.solid,
        ),
      ),
      child: const Row(
        children: [
          Icon(Icons.library_books_outlined),
          SizedBox(width: 12),
          Expanded(child: Text('还没有导入书籍。先用内置样书验证阅读器。')),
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
                  'P0.0 验收链路',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 12),
            const _CheckLine('Flutter 3.50.1 / Android SDK 36'),
            const _CheckLine('EPUB 渲染 + CFI 位置保存/恢复'),
            const _CheckLine('Hy-MT3 Q8_0 本地模型加载与单段翻译'),
            const _CheckLine('真机 8GB 连续翻译 30 分钟（P0.4）'),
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

class _SampleBook {
  const _SampleBook({
    required this.id,
    required this.title,
    required this.assetPath,
  });

  final String id;
  final String title;
  final String assetPath;
}
