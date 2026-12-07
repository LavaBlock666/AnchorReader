import 'package:material_ui/material_ui.dart';

import '../../domain/reader/typography_settings.dart';

class TypographyControls extends StatelessWidget {
  const TypographyControls({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final TypographySettings settings;
  final ValueChanged<TypographySettings> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('预设', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            _presetChip(context, '紧凑', _compact()),
            _presetChip(context, '标准', TypographySettings.defaults),
            _presetChip(context, '宽松', _loose()),
          ],
        ),
        const SizedBox(height: 12),
        _slider(
          context,
          label: '行距',
          value: settings.lineHeight,
          min: 1.2,
          max: 2.5,
          divisions: 26,
          labelText: settings.lineHeight.toStringAsFixed(2),
          onChanged: (value) =>
              onChanged(settings.copyWith(lineHeight: value)),
        ),
        _slider(
          context,
          label: '段间距',
          value: settings.paragraphSpacingEm,
          min: 0,
          max: 3,
          divisions: 30,
          labelText: '${settings.paragraphSpacingEm.toStringAsFixed(2)} em',
          onChanged: (value) =>
              onChanged(settings.copyWith(paragraphSpacingEm: value)),
        ),
        _slider(
          context,
          label: '字间距',
          value: settings.letterSpacingEm,
          min: -0.05,
          max: 0.2,
          divisions: 25,
          labelText: '${settings.letterSpacingEm.toStringAsFixed(2)} em',
          onChanged: (value) =>
              onChanged(settings.copyWith(letterSpacingEm: value)),
        ),
        _slider(
          context,
          label: '词间距',
          value: settings.wordSpacingEm,
          min: 0,
          max: 0.5,
          divisions: 20,
          labelText: '${settings.wordSpacingEm.toStringAsFixed(2)} em',
          onChanged: (value) =>
              onChanged(settings.copyWith(wordSpacingEm: value)),
        ),
        const Divider(),
        Text('首行缩进', style: theme.textTheme.titleSmall),
        DropdownButton<FirstLineIndentMode>(
          isExpanded: true,
          value: settings.firstLineIndentMode,
          items: const [
            DropdownMenuItem(
              value: FirstLineIndentMode.followBook,
              child: Text('跟随 EPUB'),
            ),
            DropdownMenuItem(
              value: FirstLineIndentMode.custom,
              child: Text('自定义'),
            ),
          ],
          onChanged: (value) {
            if (value != null) {
              onChanged(settings.copyWith(firstLineIndentMode: value));
            }
          },
        ),
        if (settings.firstLineIndentMode == FirstLineIndentMode.followBook)
          _slider(
            context,
            label: 'EPUB 未设置时',
            value: settings.firstLineIndentFallbackEm,
            min: 0,
            max: 4,
            divisions: 40,
            labelText:
                '${settings.firstLineIndentFallbackEm.toStringAsFixed(2)} em',
            onChanged: (value) => onChanged(
              settings.copyWith(firstLineIndentFallbackEm: value),
            ),
          )
        else
          _slider(
            context,
            label: '自定义缩进',
            value: settings.firstLineIndentEm,
            min: 0,
            max: 4,
            divisions: 40,
            labelText: '${settings.firstLineIndentEm.toStringAsFixed(2)} em',
            onChanged: (value) =>
                onChanged(settings.copyWith(firstLineIndentEm: value)),
          ),
        const Divider(),
        Text('页边距', style: theme.textTheme.titleSmall),
        _slider(
          context,
          label: '上边距',
          value: settings.marginTop,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${settings.marginTop.round()} dp',
          onChanged: (value) => onChanged(settings.copyWith(marginTop: value)),
        ),
        _slider(
          context,
          label: '下边距',
          value: settings.marginBottom,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${settings.marginBottom.round()} dp',
          onChanged: (value) =>
              onChanged(settings.copyWith(marginBottom: value)),
        ),
        _slider(
          context,
          label: '左边距',
          value: settings.marginLeft,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${settings.marginLeft.round()} dp',
          onChanged: (value) => onChanged(settings.copyWith(marginLeft: value)),
        ),
        _slider(
          context,
          label: '右边距',
          value: settings.marginRight,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${settings.marginRight.round()} dp',
          onChanged: (value) =>
              onChanged(settings.copyWith(marginRight: value)),
        ),
        const Divider(),
        Text('对齐与字体', style: theme.textTheme.titleSmall),
        DropdownButton<TypographyAlignMode>(
          isExpanded: true,
          value: settings.alignMode,
          items: const [
            DropdownMenuItem(
              value: TypographyAlignMode.followBook,
              child: Text('跟随 EPUB'),
            ),
            DropdownMenuItem(
              value: TypographyAlignMode.start,
              child: Text('左对齐'),
            ),
            DropdownMenuItem(
              value: TypographyAlignMode.justify,
              child: Text('两端对齐'),
            ),
          ],
          onChanged: (value) {
            if (value != null) {
              onChanged(settings.copyWith(alignMode: value));
            }
          },
        ),
        const SizedBox(height: 8),
        DropdownButton<ReaderFontFamily>(
          isExpanded: true,
          value: settings.fontFamily,
          items: const [
            DropdownMenuItem(
              value: ReaderFontFamily.system,
              child: Text('系统默认'),
            ),
            DropdownMenuItem(
              value: ReaderFontFamily.serif,
              child: Text('衬线 Serif'),
            ),
            DropdownMenuItem(
              value: ReaderFontFamily.sansSerif,
              child: Text('无衬线 Sans'),
            ),
          ],
          onChanged: (value) {
            if (value != null) {
              onChanged(settings.copyWith(fontFamily: value));
            }
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('英文连字符'),
          subtitle: const Text('英文长词软连字符断行（内置 en_US 词典）'),
          value: settings.hyphenation,
          onChanged: (value) =>
              onChanged(settings.copyWith(hyphenation: value)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => onChanged(TypographySettings.defaults),
            child: const Text('恢复默认'),
          ),
        ),
      ],
    );
  }

  Widget _presetChip(BuildContext context, String label, TypographySettings preset) {
    return ActionChip(
      label: Text(label),
      onPressed: () => onChanged(preset),
    );
  }

  Widget _slider(
    BuildContext context, {
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String labelText,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label：$labelText'),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  TypographySettings _compact() {
    return TypographySettings.defaults.copyWith(
      lineHeight: 1.45,
      paragraphSpacingEm: 0.3,
      marginTop: 8,
      marginBottom: 8,
      marginLeft: 12,
      marginRight: 12,
    );
  }

  TypographySettings _loose() {
    return TypographySettings.defaults.copyWith(
      lineHeight: 1.95,
      paragraphSpacingEm: 1.0,
      marginTop: 20,
      marginBottom: 20,
      marginLeft: 28,
      marginRight: 28,
    );
  }
}
