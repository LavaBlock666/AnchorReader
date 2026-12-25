import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/app_toast.dart';
import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/epub/epub_parser_service.dart';

Future<void> showBookCoverPickerSheet(
  BuildContext context, {
  required ShelfBook book,
  required BookRepository repository,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => _BookCoverPickerSheet(
      book: book,
      repository: repository,
    ),
  );
}

class _BookCoverPickerSheet extends StatefulWidget {
  const _BookCoverPickerSheet({
    required this.book,
    required this.repository,
  });

  final ShelfBook book;
  final BookRepository repository;

  @override
  State<_BookCoverPickerSheet> createState() => _BookCoverPickerSheetState();
}

class _BookCoverPickerSheetState extends State<_BookCoverPickerSheet> {
  static const int _maxExternalImageBytes = 20 * 1024 * 1024;
  bool _busy = false;

  Future<void> _pickFromEpub() async {
    if (_busy) return;
    final selected = await showDialog<EpubExtractedImage>(
      context: context,
      builder: (context) => _EpubImagePickerDialog(
        bookTitle: widget.book.title,
        filePath: widget.book.filePath,
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.setBookCoverBytes(
        bookId: widget.book.id,
        bytes: selected.bytes,
        extension: selected.extension,
        markCustom: true,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast(context, '已更新封面');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppToast(context, '设置封面失败：$error');
    }
  }

  Future<void> _pickFromExternal() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFile(type: FileType.image);
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final length = await picked.length() ?? 0;
      if (length > _maxExternalImageBytes) {
        if (!mounted) return;
        setState(() => _busy = false);
        showAppToast(context, '图片体积过大，请选择 20MB 以内的图片');
        return;
      }
      final Uint8List bytes;
      final path = picked.path;
      if (path != null) {
        bytes = await File(path).readAsBytes();
      } else {
        bytes = await picked.readAsBytes();
      }
      if (bytes.isEmpty) {
        if (!mounted) return;
        setState(() => _busy = false);
        showAppToast(context, '所选图片为空');
        return;
      }
      final dot = picked.name.lastIndexOf('.');
      final ext = dot >= 0 && dot < picked.name.length - 1
          ? picked.name.substring(dot + 1)
          : 'jpg';
      await widget.repository.setBookCoverBytes(
        bookId: widget.book.id,
        bytes: bytes,
        extension: ext,
        markCustom: true,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast(context, '已更新封面');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppToast(context, '选择图片失败：$error');
    }
  }

  Future<void> _resetToDefault() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final restored = await widget.repository.resetBookCoverToDefault(
        widget.book.id,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast(context, restored ? '已恢复默认封面' : '本书无图片，已使用文字封面');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppToast(context, '恢复失败：$error');
    }
  }

  Future<void> _useTextCover() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.repository.clearBookCover(widget.book.id, markCustom: true);
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast(context, '已切换为文字封面');
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppToast(context, '切换失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(
              '设置封面',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              widget.book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
          ),
          const Divider(height: 1),
          ListTile(
            enabled: !_busy,
            leading: const Icon(Icons.collections_outlined),
            title: const Text('从本书图片选择'),
            subtitle: const Text('从当前 EPUB 提取可选插图或封面图'),
            onTap: _pickFromEpub,
          ),
          ListTile(
            enabled: !_busy,
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('从相册 / 文件选择'),
            subtitle: const Text('选取本地图片作为书籍封面'),
            onTap: _pickFromExternal,
          ),
          ListTile(
            enabled: !_busy,
            leading: const Icon(Icons.restore_outlined),
            title: const Text('恢复默认封面'),
            subtitle: const Text('重新使用书内默认封面或首张有效图片'),
            onTap: _resetToDefault,
          ),
          ListTile(
            enabled: !_busy,
            leading: const Icon(Icons.text_fields_outlined),
            title: const Text('使用文字封面'),
            subtitle: const Text('清除图片封面，恢复彩色首字样式'),
            onTap: _useTextCover,
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

class _EpubImagePickerDialog extends StatefulWidget {
  const _EpubImagePickerDialog({
    required this.bookTitle,
    required this.filePath,
  });

  final String bookTitle;
  final String filePath;

  @override
  State<_EpubImagePickerDialog> createState() => _EpubImagePickerDialogState();
}

class _EpubImagePickerDialogState extends State<_EpubImagePickerDialog> {
  late final Future<List<EpubExtractedImage>> _imagesFuture;

  @override
  void initState() {
    super.initState();
    _imagesFuture = _load();
  }

  Future<List<EpubExtractedImage>> _load() async {
    final file = File(widget.filePath);
    if (!file.existsSync()) return const <EpubExtractedImage>[];
    final path = file.path;
    return Isolate.run<List<EpubExtractedImage>>(() async {
      final bytes = await File(path).readAsBytes();
      return EpubParserService.listImagesFromBytes(bytes);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('从本书图片选择'),
      content: SizedBox(
        width: 460,
        height: 420,
        child: FutureBuilder<List<EpubExtractedImage>>(
          future: _imagesFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(child: Text('读取书内图片失败：${snapshot.error}'));
            }
            final images = snapshot.data ?? const <EpubExtractedImage>[];
            if (images.isEmpty) {
              return const Center(child: Text('本书不包含可选图片'));
            }
            return GridView.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 0.72,
              ),
              itemCount: images.length,
              itemBuilder: (context, index) {
                final item = images[index];
                final sizeLabel = (item.width > 0 && item.height > 0)
                    ? '${item.width}×${item.height}'
                    : item.extension.toUpperCase();
                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => Navigator.of(context).pop(item),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                      border: item.isCoverHint
                          ? Border.all(
                              color: theme.colorScheme.primary,
                              width: 2,
                            )
                          : null,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            item.bytes,
                            fit: BoxFit.cover,
                            cacheWidth: 240,
                            errorBuilder: (context, error, stack) => const Icon(
                              Icons.broken_image_outlined,
                            ),
                          ),
                          if (item.isCoverHint)
                            Positioned(
                              top: 4,
                              left: 4,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '封面',
                                  style: TextStyle(
                                    color: theme.colorScheme.onPrimary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              color: Colors.black.withValues(alpha: 0.56),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 2,
                              ),
                              child: Text(
                                sizeLabel,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}
