import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/palette.dart';
import '../../app/theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../domain/reader/translation_block_style.dart';
import '../../domain/theme/app_theme_config.dart';
import 'reader_settings_widgets.dart';

enum _ColorSlot {
  background('背景色'),
  ink('正文文字'),
  translation('译文文字'),
  brand('强调 / 主色');

  const _ColorSlot(this.label);

  final String label;
}

const _slotSwatches = <_ColorSlot, List<int>>{
  _ColorSlot.background: [
    0xFFF6F0E4, // 暖纸
    0xFFFFFFFF, // 纯白
    0xFFF5F5F5, // 柔灰白
    0xFFE8F1E4, // 护眼绿
    0xFFEAF2F8, // 淡青蓝
    0xFFFBF0E4, // 杏仁暖色
    0xFF15181C, // 夜间墨黑
    0xFF1E1B18, // 暖夜深棕
    0xFF121C18, // 深松夜色
    0xFF000000, // 纯黑
  ],
  _ColorSlot.ink: [
    0xFF2B2118, // 暖棕黑
    0xFF1F1F1F, // 深墨灰
    0xFF1E2D24, // 深森绿
    0xFF1B2430, // 午夜蓝灰
    0xFF000000, // 纯黑
    0xFFD5D8DC, // 夜间柔白
    0xFFE6DEC8, // 暖夜米白
    0xFFC7DACD, // 浅灰绿
    0xFFFFFFFF, // 纯白
  ],
  _ColorSlot.translation: [
    0xFF3A4A5A, //  slate 蓝灰
    0xFF5A4630, // 暖褐
    0xFF335244, // 墨绿
    0xFF4B5563, // 中灰
    0xFF2F4F6F, // 深海蓝
    0xFF9EB0C2, // 夜间浅灰蓝
    0xFFC2B29B, // 夜间暖米
    0xFF98BBA8, // 夜间浅绿
    0xFFB8C0CC, // 夜间银灰
  ],
  _ColorSlot.brand: [
    0xFF99714E, // 暖棕
    0xFF3F5973, // 钢青蓝
    0xFF3F6B54, // 森林绿
    0xFF6B4C6E, // 梅子紫
    0xFF8C4A43, // 砖红
    0xFF7FA6C9, // 夜间柔蓝
    0xFFD09D6C, // 夜间琥珀
    0xFF7CB595, // 夜间青绿
    0xFF9E8CC7, // 夜间浅紫
  ],
};

class CustomThemeEditorPage extends StatefulWidget {
  const CustomThemeEditorPage({
    super.key,
    required this.initialConfig,
    required this.translationBlockStyle,
    required this.onSave,
    this.onReset,
  });

  final CustomThemeConfig initialConfig;
  final TranslationBlockStyle translationBlockStyle;
  final Future<void> Function(CustomThemeConfig config) onSave;
  final Future<void> Function()? onReset;

  @override
  State<CustomThemeEditorPage> createState() => _CustomThemeEditorPageState();
}

class _CustomThemeEditorPageState extends State<CustomThemeEditorPage> {
  late CustomThemeConfig _draft;
  _ColorSlot? _expandedSlot = _ColorSlot.background;
  late final TextEditingController _hexController;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _draft = widget.initialConfig;
    _hexController = TextEditingController(
      text: _formatHex(_colorValueForSlot(_ColorSlot.background)),
    );
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  int _colorValueForSlot(_ColorSlot slot) {
    switch (slot) {
      case _ColorSlot.background:
        return _draft.background;
      case _ColorSlot.ink:
        return _draft.ink;
      case _ColorSlot.translation:
        return _draft.translation;
      case _ColorSlot.brand:
        return _draft.brand;
    }
  }

  void _setColorForSlot(_ColorSlot slot, int value, {bool syncHex = true}) {
    final opaque = value | 0xFF000000;
    setState(() {
      switch (slot) {
        case _ColorSlot.background:
          _draft = _draft.copyWith(background: opaque);
        case _ColorSlot.ink:
          _draft = _draft.copyWith(ink: opaque);
        case _ColorSlot.translation:
          _draft = _draft.copyWith(translation: opaque);
        case _ColorSlot.brand:
          _draft = _draft.copyWith(brand: opaque);
      }
      if (syncHex && _expandedSlot == slot) {
        _syncHexController(opaque);
      }
    });
  }

  void _syncHexController(int colorValue) {
    final formatted = _formatHex(colorValue);
    if (_hexController.text != formatted) {
      _hexController.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    }
  }

  String _formatHex(int colorValue) {
    final rgb = colorValue & 0x00FFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  int? _tryParseHex(String raw) {
    final cleaned = raw.trim().replaceFirst('#', '');
    if (cleaned.length != 6) return null;
    final parsed = int.tryParse(cleaned, radix: 16);
    if (parsed == null) return null;
    return 0xFF000000 | parsed;
  }

  void _toggleSlot(_ColorSlot slot) {
    setState(() {
      if (_expandedSlot == slot) {
        _expandedSlot = null;
      } else {
        _expandedSlot = slot;
        _syncHexController(_colorValueForSlot(slot));
      }
    });
  }

  void _applyPreset(AppThemePreset preset) {
    setState(() {
      _draft = CustomThemeConfig.fromPreset(preset);
      if (_expandedSlot != null) {
        _syncHexController(_colorValueForSlot(_expandedSlot!));
      }
    });
  }

  Future<void> _resetToDefault() async {
    if (_saving) return;
    if (widget.onReset != null) {
      await widget.onReset!.call();
    }
    if (!mounted) return;
    setState(() {
      _draft = CustomThemeConfig.defaults;
      if (_expandedSlot != null) {
        _syncHexController(_colorValueForSlot(_expandedSlot!));
      }
    });
    showAppToast(context, '已恢复默认配色');
  }

  Future<void> _saveAndApply() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(_draft);
      if (!mounted) return;
      showAppToast(context, '已应用自定义主题');
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeTheme = Theme.of(context);
    final previewPreset = _draft.toPreset();
    final previewColors = AnchorColors.fromPreset(previewPreset);
    final previewTheme = buildAnchorTheme(colors: previewColors);
    final contrast = colorContrastRatio(
      previewColors.paper,
      previewColors.ink,
    );
    final lowContrast = contrast < 3.0;
    final keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemOverlayStyleForSurface(
        activeTheme.scaffoldBackgroundColor,
        activeTheme.scaffoldBackgroundColor,
      ),
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: const Text('自定义主题'),
          actions: [
            TextButton(
              onPressed: _saving ? null : _resetToDefault,
              child: const Text('恢复默认'),
            ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  24 + keyboardBottom,
                ),
                children: [
                  _buildLivePreview(
                    previewTheme: previewTheme,
                    previewColors: previewColors,
                    lowContrast: lowContrast,
                    contrast: contrast,
                  ),
                  const SizedBox(height: 12),
                  const SettingsSectionHeader('基于内置预设初始化'),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final preset in appThemePresets)
                        ActionChip(
                          avatar: _DualColorDot(
                            bg: preset.backgroundColor,
                            accent: preset.brandColor,
                          ),
                          label: Text(preset.name),
                          onPressed: () => _applyPreset(preset),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const SettingsSectionHeader('颜色与圆角'),
                  const SizedBox(height: 2),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (var i = 0; i < _ColorSlot.values.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          _buildColorSlotTile(_ColorSlot.values[i]),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '控件圆角：${_draft.cardRadius.round()} dp',
                            style: activeTheme.textTheme.bodyLarge,
                          ),
                          Slider(
                            value: _draft.cardRadius,
                            min: CustomThemeConfig.minCardRadius,
                            max: CustomThemeConfig.maxCardRadius,
                            divisions: (CustomThemeConfig.maxCardRadius -
                                    CustomThemeConfig.minCardRadius)
                                .round(),
                            onChanged: (value) => setState(() {
                              _draft = _draft.copyWith(
                                cardRadius: value.roundToDouble(),
                              );
                            }),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : _saveAndApply,
                    child: Text(_saving ? '保存中…' : '保存并应用'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLivePreview({
    required ThemeData previewTheme,
    required AnchorColors previewColors,
    required bool lowContrast,
    required double contrast,
  }) {
    final trDecoration = buildTranslationBlockDecoration(
      style: widget.translationBlockStyle,
      theme: previewTheme,
      colors: previewColors,
    );
    final trStyle = buildTranslationTextStyle(
      style: widget.translationBlockStyle,
      baseStyle: (previewTheme.textTheme.bodyMedium ?? const TextStyle())
          .copyWith(fontSize: 14, height: 1.5),
      colors: previewColors,
    );

    return Theme(
      data: previewTheme,
      child: Material(
        color: previewColors.paper,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(previewColors.cardRadius),
          side: BorderSide(color: previewTheme.colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: previewColors.topBar,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Row(
                children: [
                  Text(
                    'AnchorReader',
                    style: TextStyle(
                      color: previewColors.onTopBar,
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: previewColors.paper,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(10),
                      ),
                    ),
                    child: Text(
                      '书架',
                      style: TextStyle(
                        color: previewColors.ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Call me Ishmael.',
                            style: previewTheme.textTheme.bodyLarge?.copyWith(
                              color: previewColors.ink,
                              fontSize: 15,
                            ),
                          ),
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(top: 8),
                            padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                            decoration: trDecoration,
                            child: Text('叫我以实玛利。', style: trStyle),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              FilledButton(
                                onPressed: () {},
                                style: previewTheme.filledButtonTheme.style
                                    ?.copyWith(
                                  padding: const WidgetStatePropertyAll(
                                    EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                  ),
                                  minimumSize: const WidgetStatePropertyAll(
                                    Size(0, 32),
                                  ),
                                ),
                                child: const Text('主按钮'),
                              ),
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: () {},
                                style: previewTheme.outlinedButtonTheme.style
                                    ?.copyWith(
                                  padding: const WidgetStatePropertyAll(
                                    EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                  ),
                                  minimumSize: const WidgetStatePropertyAll(
                                    Size(0, 32),
                                  ),
                                ),
                                child: const Text('次按钮'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        previewColors.isDark
                            ? Icons.dark_mode_outlined
                            : Icons.light_mode_outlined,
                        size: 16,
                        color: previewTheme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        previewColors.isDark ? '自动识别：深色模式' : '自动识别：浅色模式',
                        style: previewTheme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                  if (lowContrast) ...[
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: previewTheme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: previewTheme.colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              '背景与正文对比度偏低（${contrast.toStringAsFixed(1)}:1），可能影响阅读',
                              style: previewTheme.textTheme.bodySmall?.copyWith(
                                color:
                                    previewTheme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildColorSlotTile(_ColorSlot slot) {
    final theme = Theme.of(context);
    final value = _colorValueForSlot(slot);
    final color = Color(value);
    final expanded = _expandedSlot == slot;
    final swatches = _slotSwatches[slot] ?? const <int>[];
    final r = (value >> 16) & 0xFF;
    final g = (value >> 8) & 0xFF;
    final b = value & 0xFF;

    return Column(
      children: [
        ListTile(
          onTap: () => _toggleSlot(slot),
          leading: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: theme.colorScheme.outline),
            ),
          ),
          title: Text(slot.label),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _formatHex(value),
                style: theme.textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                ),
              ),
              const SizedBox(width: 6),
              Icon(expanded ? Icons.expand_less : Icons.expand_more),
            ],
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final swatch in swatches)
                      InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _setColorForSlot(slot, swatch),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Color(swatch),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: swatch == value
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.outlineVariant,
                              width: swatch == value ? 2.5 : 1.0,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _hexController,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                    LengthLimitingTextInputFormatter(7),
                  ],
                  decoration: const InputDecoration(
                    labelText: 'HEX 颜色（如 #F6F0E4）',
                    isDense: true,
                  ),
                  onChanged: (raw) {
                    final parsed = _tryParseHex(raw);
                    if (parsed != null) {
                      _setColorForSlot(slot, parsed, syncHex: false);
                    }
                  },
                ),
                const SizedBox(height: 8),
                _RgbSliderRow(
                  label: 'R',
                  value: r,
                  activeColor: Colors.red.shade400,
                  onChanged: (next) => _setColorForSlot(
                    slot,
                    (0xFF << 24) | (next << 16) | (g << 8) | b,
                  ),
                ),
                _RgbSliderRow(
                  label: 'G',
                  value: g,
                  activeColor: Colors.green.shade500,
                  onChanged: (next) => _setColorForSlot(
                    slot,
                    (0xFF << 24) | (r << 16) | (next << 8) | b,
                  ),
                ),
                _RgbSliderRow(
                  label: 'B',
                  value: b,
                  activeColor: Colors.blue.shade400,
                  onChanged: (next) => _setColorForSlot(
                    slot,
                    (0xFF << 24) | (r << 16) | (g << 8) | next,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _RgbSliderRow extends StatelessWidget {
  const _RgbSliderRow({
    required this.label,
    required this.value,
    required this.activeColor,
    required this.onChanged,
  });

  final String label;
  final int value;
  final Color activeColor;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 18,
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            activeColor: activeColor,
            onChanged: (next) => onChanged(next.round().clamp(0, 255)),
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(
            value.toString(),
            textAlign: TextAlign.end,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    );
  }
}

class _DualColorDot extends StatelessWidget {
  const _DualColorDot({required this.bg, required this.accent});

  final Color bg;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: Border.all(color: accent, width: 2.5),
      ),
    );
  }
}
