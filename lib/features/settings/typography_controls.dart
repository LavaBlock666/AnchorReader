import 'package:material_ui/material_ui.dart';

import '../../domain/reader/typography_settings.dart';

class TypographyControls extends StatefulWidget {
  const TypographyControls({
    super.key,
    required this.settings,
    required this.onChanged,
  });

  final TypographySettings settings;
  final ValueChanged<TypographySettings> onChanged;

  @override
  State<TypographyControls> createState() => _TypographyControlsState();
}

class _TypographyControlsState extends State<TypographyControls> {
  late TypographySettings _draft;

  @override
  void initState() {
    super.initState();
    _draft = widget.settings;
  }

  @override
  void didUpdateWidget(TypographyControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      _draft = widget.settings;
    }
  }

  void _preview(TypographySettings next) {
    setState(() => _draft = next);
  }

  void _commit(TypographySettings next) {
    setState(() => _draft = next);
    widget.onChanged(next);
  }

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
            _presetChip(context, '紧凑', TypographySettings.compact),
            _presetChip(context, '标准', TypographySettings.defaults),
            _presetChip(context, '宽松', TypographySettings.loose),
          ],
        ),
        const SizedBox(height: 12),
        _slider(
          context,
          label: '行距',
          value: _draft.lineHeight,
          min: 1.2,
          max: 2.5,
          divisions: 26,
          labelText: _draft.lineHeight.toStringAsFixed(2),
          onChanged: (value) =>
              _preview(_draft.copyWith(lineHeight: value)),
          onChangeEnd: (value) =>
              _commit(_draft.copyWith(lineHeight: value)),
        ),
        _slider(
          context,
          label: '段间距',
          value: _draft.paragraphSpacingEm,
          min: 0,
          max: 3,
          divisions: 30,
          labelText: '${_draft.paragraphSpacingEm.toStringAsFixed(2)} em',
          onChanged: (value) =>
              _preview(_draft.copyWith(paragraphSpacingEm: value)),
          onChangeEnd: (value) =>
              _commit(_draft.copyWith(paragraphSpacingEm: value)),
        ),
        _slider(
          context,
          label: '字间距',
          value: _draft.letterSpacingEm,
          min: -0.05,
          max: 0.2,
          divisions: 25,
          labelText: '${_draft.letterSpacingEm.toStringAsFixed(2)} em',
          onChanged: (value) =>
              _preview(_draft.copyWith(letterSpacingEm: value)),
          onChangeEnd: (value) =>
              _commit(_draft.copyWith(letterSpacingEm: value)),
        ),
        _slider(
          context,
          label: '词间距',
          value: _draft.wordSpacingEm,
          min: 0,
          max: 0.5,
          divisions: 20,
          labelText: '${_draft.wordSpacingEm.toStringAsFixed(2)} em',
          onChanged: (value) =>
              _preview(_draft.copyWith(wordSpacingEm: value)),
          onChangeEnd: (value) =>
              _commit(_draft.copyWith(wordSpacingEm: value)),
        ),
        const Divider(),
        Text('首行缩进', style: theme.textTheme.titleSmall),
        DropdownButton<FirstLineIndentMode>(
          isExpanded: true,
          value: _draft.firstLineIndentMode,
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
              _commit(_draft.copyWith(firstLineIndentMode: value));
            }
          },
        ),
        if (_draft.firstLineIndentMode == FirstLineIndentMode.followBook)
          _slider(
            context,
            label: 'EPUB 未设置时',
            value: _draft.firstLineIndentFallbackEm,
            min: 0,
            max: 4,
            divisions: 40,
            labelText:
                '${_draft.firstLineIndentFallbackEm.toStringAsFixed(2)} em',
            onChanged: (value) => _preview(
              _draft.copyWith(firstLineIndentFallbackEm: value),
            ),
            onChangeEnd: (value) => _commit(
              _draft.copyWith(firstLineIndentFallbackEm: value),
            ),
          )
        else
          _slider(
            context,
            label: '自定义缩进',
            value: _draft.firstLineIndentEm,
            min: 0,
            max: 4,
            divisions: 40,
            labelText: '${_draft.firstLineIndentEm.toStringAsFixed(2)} em',
            onChanged: (value) =>
                _preview(_draft.copyWith(firstLineIndentEm: value)),
            onChangeEnd: (value) =>
                _commit(_draft.copyWith(firstLineIndentEm: value)),
          ),
        const Divider(),
        Text('页边距', style: theme.textTheme.titleSmall),
        _slider(
          context,
          label: '上边距',
          value: _draft.marginTop,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${_draft.marginTop.round()} dp',
          onChanged: (value) => _preview(_draft.copyWith(marginTop: value)),
          onChangeEnd: (value) => _commit(_draft.copyWith(marginTop: value)),
        ),
        _slider(
          context,
          label: '下边距',
          value: _draft.marginBottom,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${_draft.marginBottom.round()} dp',
          onChanged: (value) =>
              _preview(_draft.copyWith(marginBottom: value)),
          onChangeEnd: (value) =>
              _commit(_draft.copyWith(marginBottom: value)),
        ),
        _slider(
          context,
          label: '左边距',
          value: _draft.marginLeft,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${_draft.marginLeft.round()} dp',
          onChanged: (value) => _preview(_draft.copyWith(marginLeft: value)),
          onChangeEnd: (value) => _commit(_draft.copyWith(marginLeft: value)),
        ),
        _slider(
          context,
          label: '右边距',
          value: _draft.marginRight,
          min: 0,
          max: 80,
          divisions: 80,
          labelText: '${_draft.marginRight.round()} dp',
          onChanged: (value) =>
              _preview(_draft.copyWith(marginRight: value)),
          onChangeEnd: (value) =>
              _commit(_draft.copyWith(marginRight: value)),
        ),
        const Divider(),
        Text('对齐与字体', style: theme.textTheme.titleSmall),
        DropdownButton<TypographyAlignMode>(
          isExpanded: true,
          value: _draft.alignMode,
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
              _commit(_draft.copyWith(alignMode: value));
            }
          },
        ),
        const SizedBox(height: 8),
        DropdownButton<ReaderFontFamily>(
          isExpanded: true,
          value: _draft.fontFamily,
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
              _commit(_draft.copyWith(fontFamily: value));
            }
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('英文连字符'),
          subtitle: const Text('英文长词软连字符断行（内置 en_US 词典）'),
          value: _draft.hyphenation,
          onChanged: (value) =>
              _commit(_draft.copyWith(hyphenation: value)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => _commit(TypographySettings.defaults),
            child: const Text('恢复默认'),
          ),
        ),
      ],
    );
  }

  Widget _presetChip(
    BuildContext context,
    String label,
    TypographySettings preset,
  ) {
    return ChoiceChip(
      label: Text(label),
      selected: _draft.matchesDensityPreset(preset),
      onSelected: (_) => _commit(_draft.applyDensityPreset(preset)),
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
    required ValueChanged<double> onChangeEnd,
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
          onChangeEnd: onChangeEnd,
        ),
      ],
    );
  }
}
