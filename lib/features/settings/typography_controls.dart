import 'package:material_ui/material_ui.dart';

import '../../core/widgets/compact_option_row.dart';
import '../../domain/reader/typography/typography_settings.dart';
import 'reader_settings_widgets.dart';

class TypographyControls extends StatefulWidget {
  const TypographyControls({
    super.key,
    required this.settings,
    required this.onChanged,
    this.verticalScroll = false,
    this.keepTranslationTogether,
    this.onKeepTranslationTogetherChanged,
  });

  final TypographySettings settings;
  final ValueChanged<TypographySettings> onChanged;
  final bool verticalScroll;
  final bool? keepTranslationTogether;
  final ValueChanged<bool>? onKeepTranslationTogetherChanged;

  @override
  State<TypographyControls> createState() => _TypographyControlsState();
}

class _TypographyControlsState extends State<TypographyControls> {
  late TypographySettings _draft;
  late double _lastCustomIndentEm;

  @override
  void initState() {
    super.initState();
    _draft = widget.settings;
    _lastCustomIndentEm =
        _draft.firstLineIndentEm > 0 ? _draft.firstLineIndentEm : 1.5;
  }

  @override
  void didUpdateWidget(TypographyControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      _draft = widget.settings;
      if (_draft.firstLineIndentMode == FirstLineIndentMode.custom &&
          _draft.firstLineIndentEm > 0) {
        _lastCustomIndentEm = _draft.firstLineIndentEm;
      }
    }
  }

  void _preview(TypographySettings next) {
    setState(() => _draft = next);
  }

  void _commit(TypographySettings next) {
    setState(() => _draft = next);
    widget.onChanged(next);
  }

  TypographySettings _updateHorizontalMargin({
    required double value,
    required bool isLeft,
  }) {
    if (_draft.syncHorizontalMargins) {
      return _draft.copyWith(marginLeft: value, marginRight: value);
    }
    return isLeft
        ? _draft.copyWith(marginLeft: value)
        : _draft.copyWith(marginRight: value);
  }

  void _resetLayoutDefaults() {
    // 字体与字重属于「阅读 -> 显示」，重置布局时不覆盖它们。
    final reset = TypographySettings.defaults.copyWith(
      fontId: _draft.fontId,
      fontWeight: _draft.fontWeight,
    );
    _commit(reset);
    widget.onKeepTranslationTogetherChanged?.call(true);
  }

  @override
  Widget build(BuildContext context) {
    final isFollowBookIndent =
        _draft.firstLineIndentMode == FirstLineIndentMode.followBook;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsSectionHeader('预设'),
        CompactOptionRow<String>(
          items: const [
            CompactOptionItem(value: 'compact', label: '紧凑'),
            CompactOptionItem(value: 'standard', label: '标准'),
            CompactOptionItem(value: 'loose', label: '宽松'),
          ],
          selectedValue: _draft.matchesDensityPreset(TypographySettings.compact)
              ? 'compact'
              : _draft.matchesDensityPreset(TypographySettings.defaults)
                  ? 'standard'
                  : _draft.matchesDensityPreset(TypographySettings.loose)
                      ? 'loose'
                      : '',
          onSelected: (id) {
            final preset = switch (id) {
              'compact' => TypographySettings.compact,
              'loose' => TypographySettings.loose,
              _ => TypographySettings.defaults,
            };
            _commit(_draft.applyDensityPreset(preset));
          },
        ),
        const SettingsSectionHeader('段落'),
        SettingDropdownRow<TypographyAlignMode>(
          label: '对齐方式',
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
          onChanged: (value) => _commit(_draft.copyWith(alignMode: value)),
        ),
        const SizedBox(height: 6),
        SettingDropdownRow<HeadingAlignMode>(
          label: '章节标题对齐',
          value: _draft.headingAlignMode,
          items: const [
            DropdownMenuItem(
              value: HeadingAlignMode.center,
              child: Text('强制居中'),
            ),
            DropdownMenuItem(
              value: HeadingAlignMode.followBook,
              child: Text('跟随原书'),
            ),
          ],
          onChanged: (value) =>
              _commit(_draft.copyWith(headingAlignMode: value)),
        ),
        const SizedBox(height: 6),
        SettingDropdownRow<FirstLetterMode>(
          label: '章首首字母样式',
          value: _draft.firstLetterMode,
          items: const [
            DropdownMenuItem(
              value: FirstLetterMode.followBook,
              child: Text('跟随原书'),
            ),
            DropdownMenuItem(
              value: FirstLetterMode.normal,
              child: Text('还原普通首字'),
            ),
          ],
          onChanged: (value) =>
              _commit(_draft.copyWith(firstLetterMode: value)),
        ),
        const SizedBox(height: 8),
        _slider(
          context,
          label: '行间距',
          value: _draft.lineHeight,
          min: 1.2,
          max: 3.0,
          divisions: 36,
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
          max: 4.0,
          divisions: 40,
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
        Text(
          '首行缩进：${isFollowBookIndent ? '跟随EPUB' : '${_draft.firstLineIndentEm.toStringAsFixed(2)} em'}',
        ),
        Slider(
          value: isFollowBookIndent
              ? 0
              : _draft.firstLineIndentEm.clamp(0, 4).toDouble(),
          min: 0,
          max: 4,
          divisions: 40,
          onChanged: (value) {
            _lastCustomIndentEm = value;
            _preview(
              _draft.copyWith(
                firstLineIndentMode: FirstLineIndentMode.custom,
                firstLineIndentEm: value,
              ),
            );
          },
          onChangeEnd: (value) {
            _lastCustomIndentEm = value;
            _commit(
              _draft.copyWith(
                firstLineIndentMode: FirstLineIndentMode.custom,
                firstLineIndentEm: value,
              ),
            );
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('首行缩进跟随 EPUB'),
          value: isFollowBookIndent,
          onChanged: (follow) {
            if (follow) {
              _commit(
                _draft.copyWith(
                  firstLineIndentMode: FirstLineIndentMode.followBook,
                ),
              );
            } else {
              final restore =
                  _lastCustomIndentEm > 0 ? _lastCustomIndentEm : 1.5;
              _commit(
                _draft.copyWith(
                  firstLineIndentMode: FirstLineIndentMode.custom,
                  firstLineIndentEm: restore,
                ),
              );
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
        const SettingsSectionHeader('页面'),
        if (!widget.verticalScroll) ...[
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
        ],
        if (widget.verticalScroll)
          _slider(
            context,
            label: '章节间距',
            value: _draft.chapterSpacingLines,
            min: 0,
            max: 6,
            divisions: 12,
            labelText: _draft.chapterSpacingLines ==
                    _draft.chapterSpacingLines.roundToDouble()
                ? '${_draft.chapterSpacingLines.round()} 行'
                : '${_draft.chapterSpacingLines.toStringAsFixed(1)} 行',
            onChanged: (value) => _preview(
              _draft.copyWith(
                chapterSpacingLines: (value * 2).round() / 2.0,
              ),
            ),
            onChangeEnd: (value) => _commit(
              _draft.copyWith(
                chapterSpacingLines: (value * 2).round() / 2.0,
              ),
            ),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('左右边距同步'),
          value: _draft.syncHorizontalMargins,
          onChanged: (sync) {
            if (sync) {
              _commit(
                _draft.copyWith(
                  syncHorizontalMargins: true,
                  marginRight: _draft.marginLeft,
                ),
              );
            } else {
              _commit(_draft.copyWith(syncHorizontalMargins: false));
            }
          },
        ),
        _slider(
          context,
          label: '左边距',
          value: _draft.marginLeft,
          min: 20,
          max: 80,
          divisions: 60,
          labelText: '${_draft.marginLeft.round()} dp',
          onChanged: (value) =>
              _preview(_updateHorizontalMargin(value: value, isLeft: true)),
          onChangeEnd: (value) =>
              _commit(_updateHorizontalMargin(value: value, isLeft: true)),
        ),
        _slider(
          context,
          label: '右边距',
          value: _draft.marginRight,
          min: 20,
          max: 80,
          divisions: 60,
          labelText: '${_draft.marginRight.round()} dp',
          onChanged: (value) =>
              _preview(_updateHorizontalMargin(value: value, isLeft: false)),
          onChangeEnd: (value) =>
              _commit(_updateHorizontalMargin(value: value, isLeft: false)),
        ),
        if (!widget.verticalScroll &&
            widget.keepTranslationTogether != null &&
            widget.onKeepTranslationTogetherChanged != null)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('译文与段落同页'),
            value: widget.keepTranslationTogether!,
            onChanged: widget.onKeepTranslationTogetherChanged,
          ),
        const Divider(),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: _resetLayoutDefaults,
            child: const Text('恢复默认'),
          ),
        ),
      ],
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
          value: value.clamp(min, max).toDouble(),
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
