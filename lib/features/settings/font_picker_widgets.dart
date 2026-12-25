import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/app_toast.dart';
import '../../data/services/system/custom_font_service.dart';
import '../../domain/reader/typography/font_config.dart';

/// 字体选择下拉行：按层级展示同步项、系统项、内置 OFL 字体与手动导入字体。
class FontPickerDropdownRow extends StatelessWidget {
  const FontPickerDropdownRow({
    super.key,
    required this.label,
    required this.tier,
    required this.value,
    required this.customFonts,
    required this.onChanged,
  });

  final String label;
  final FontPickerTier tier;
  final String value;
  final List<CustomFontEntry> customFonts;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final options = AppFontCatalog.optionsForTier(tier, customFonts);
    final hasValue = options.any((o) => o.id == value);
    final fallbackId = tier == FontPickerTier.translation
        ? AppFontCatalog.followBodyId
        : AppFontCatalog.systemId;
    final effectiveValue = hasValue ? value : fallbackId;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(label, style: theme.textTheme.bodyLarge),
          const SizedBox(width: 12),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 215),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.45,
                    ),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 2,
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: effectiveValue,
                        isExpanded: true,
                        isDense: true,
                        items: [
                          for (final opt in options)
                            DropdownMenuItem<String>(
                              value: opt.id,
                              child: Text(
                                opt.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: opt.fontFamily == null
                                    ? null
                                    : TextStyle(fontFamily: opt.fontFamily),
                              ),
                            ),
                        ],
                        onChanged: (next) {
                          if (next != null) onChanged(next);
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 打开「管理本地字体」弹窗，支持手动导入 `.ttf` / `.otf` / `.ttc` 与移除已导入字体。
Future<void> showCustomFontManagerDialog(
  BuildContext context, {
  required CustomFontService customFontService,
  VoidCallback? onUpdated,
}) async {
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _CustomFontManagerDialog(
      service: customFontService,
      onUpdated: onUpdated,
    ),
  );
}

class _CustomFontManagerDialog extends StatefulWidget {
  const _CustomFontManagerDialog({
    required this.service,
    this.onUpdated,
  });

  final CustomFontService service;
  final VoidCallback? onUpdated;

  @override
  State<_CustomFontManagerDialog> createState() =>
      _CustomFontManagerDialogState();
}

class _CustomFontManagerDialogState extends State<_CustomFontManagerDialog> {
  List<CustomFontEntry> _entries = const <CustomFontEntry>[];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await widget.service.listCustomFonts();
    if (!mounted) return;
    setState(() {
      _entries = list;
      _loading = false;
    });
  }

  Future<void> _importFont() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const <String>['ttf', 'otf', 'ttc'],
      );
      if (picked == null) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final Uint8List bytes;
      if (picked.path != null) {
        final file = File(picked.path!);
        if (await file.length() > CustomFontService.maxFontBytes) {
          throw const FormatException('字体文件超过 64 MB 大小上限');
        }
        bytes = await file.readAsBytes();
      } else {
        bytes = await picked.readAsBytes();
      }
      final entry = await widget.service.importFontBytes(
        originalFileName: picked.name,
        bytes: bytes,
      );
      await _reload();
      widget.onUpdated?.call();
      if (mounted) {
        showAppToast(context, '已导入字体：${entry.displayName}');
      }
    } catch (error) {
      if (mounted) {
        final msg = error is FormatException ? error.message : '$error';
        showAppToast(context, '导入字体失败：$msg');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteEntry(CustomFontEntry entry) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (confirmContext) => AlertDialog(
        title: const Text('移除自定义字体'),
        content: Text(
          '确定移除字体“${entry.displayName}”？\n'
          '正使用该字体的界面、正文或译文将自动回退至默认字体。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(confirmContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(confirmContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() => _busy = true);
    try {
      await widget.service.deleteCustomFont(entry.id);
      await _reload();
      widget.onUpdated?.call();
      if (mounted) {
        showAppToast(context, '已移除字体：${entry.displayName}');
      }
    } catch (error) {
      if (mounted) {
        showAppToast(context, '移除失败：$error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('管理本地字体'),
      content: SizedBox(
        width: 440,
        child: _loading
            ? const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '支持导入本地 `.ttf` / `.otf` 字体文件，导入后可直接用于界面、正文与译文字体选择（随全量数据打包一并备份）。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (_entries.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Center(
                        child: Text(
                          '尚未导入自定义字体',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 260),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _entries.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final item = _entries[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              item.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontFamily: item.familyName),
                            ),
                            subtitle: Text(
                              '示例：AaBbCc 汉字排印效果 (${item.fileName})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontFamily: item.familyName,
                              ),
                            ),
                            trailing: IconButton(
                              tooltip: '删除字体',
                              onPressed: _busy ? null : () => _deleteEntry(item),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                color: theme.colorScheme.error,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _busy ? null : _importFont,
                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                    label: Text(_busy ? '处理中…' : '导入字体文件 (.ttf / .otf)'),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
