import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/services/lookup_token_rules_store.dart';
import '../../data/services/model_manager.dart';
import '../../domain/notes/unified_note.dart';
import '../../domain/reader/reader_preferences.dart';
import '../../domain/reader/typography_settings.dart';
import '../../domain/theme/app_theme_config.dart';
import 'custom_theme_editor_page.dart';
import 'lookup_token_rules_editor_page.dart';
import 'reader_settings_widgets.dart';
import 'typography_controls.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  late Future<ModelStatus> _status;
  late Future<LookupTokenRulesStatus> _tokenRulesStatus;
  bool _importing = false;
  bool _updatingRules = false;
  int _section = 0;

  @override
  void initState() {
    super.initState();
    _status = ref.read(modelManagerProvider).status();
    _tokenRulesStatus = ref.read(lookupTokenRulesStoreProvider).load();
  }

  void _refresh() {
    setState(() {
      _status = ref.read(modelManagerProvider).status();
      _tokenRulesStatus =
          ref.read(lookupTokenRulesStoreProvider).load(forceReload: true);
    });
  }

  void _reloadTokenRules({bool showFeedback = false}) {
    final future =
        ref.read(lookupTokenRulesStoreProvider).load(forceReload: true);
    setState(() => _tokenRulesStatus = future);
    if (showFeedback) {
      future.then((status) {
        if (!mounted) return;
        showAppToast(
          context,
          status.parseError == null
              ? '已重新加载 Token 规则（${status.rules.totalRuleCount} 条）'
              : '模板格式错误，已回退默认：${status.parseError}',
        );
      });
    }
  }

  Future<void> _importTokenRules() async {
    setState(() => _updatingRules = true);
    try {
      final status =
          await ref.read(lookupTokenRulesStoreProvider).importFromFile();
      if (!mounted || status == null) return;
      _reloadTokenRules();
      showAppToast(context, 'Token 规则已导入（${status.rules.totalRuleCount} 条）');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '导入失败：$error');
    } finally {
      if (mounted) setState(() => _updatingRules = false);
    }
  }

  Future<void> _resetTokenRules() async {
    setState(() => _updatingRules = true);
    try {
      final status =
          await ref.read(lookupTokenRulesStoreProvider).resetToDefault();
      if (!mounted) return;
      _reloadTokenRules();
      showAppToast(context, '已恢复默认 Token 规则（${status.rules.totalRuleCount} 条）');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '恢复默认失败：$error');
    } finally {
      if (mounted) setState(() => _updatingRules = false);
    }
  }

  Future<void> _openTokenRulesEditor() async {
    final store = ref.read(lookupTokenRulesStoreProvider);
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => LookupTokenRulesEditorPage(store: store),
      ),
    );
    if (!mounted) return;
    _reloadTokenRules();
    if (saved == true) {
      showAppToast(context, 'Token 规则已保存并生效');
    }
  }

  Future<void> _importModel() async {
    setState(() => _importing = true);
    try {
      final file = await ref.read(modelManagerProvider).importModel();
      if (!mounted) return;
      if (file == null) return;
      _refresh();
      showAppToast(context, '模型已导入：${file.path}');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '模型导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openCustomThemeEditor(ReaderPreferences prefs) async {
    final repo = ref.read(bookRepositoryProvider);
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => CustomThemeEditorPage(
          initialConfig: prefs.customTheme,
          translationBlockStyle: prefs.translationBlockStyle,
          onSave: (config) async {
            await repo.setCustomTheme(config);
            await repo.setThemeId(customThemeId);
          },
          onReset: repo.resetCustomTheme,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs =
        ref.watch(readerPreferencesProvider).value ??
        ReaderPreferences.defaults;
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('设置')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: ReaderSettingsSegmentedBar(
              selected: _section,
              onChanged: (section) => setState(() => _section = section),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _section,
              children: [
                _readingPanel(context, prefs),
                _layoutPanel(context, prefs),
                _translationPanel(context, prefs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _readingPanel(BuildContext context, ReaderPreferences prefs) {
    final repo = ref.read(bookRepositoryProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        ReaderReadingSettingsSection(
          themeId: prefs.themeId,
          onThemeChanged: repo.setThemeId,
          customTheme: prefs.customTheme,
          onEditCustomTheme: () => _openCustomThemeEditor(prefs),
          typography: prefs.typography,
          onTypographyChanged: repo.setTypography,
          fontSize: prefs.fontSize,
          onFontSizeChanged: repo.setFontSize,
          brightness: prefs.brightness,
          onBrightnessChanged: repo.setBrightness,
          statusBarMode: prefs.statusBarMode,
          onStatusBarModeChanged: repo.setStatusBarMode,
          topInfoPlacement: prefs.topInfoPlacement,
          onTopInfoPlacementChanged: repo.setTopInfoPlacement,
          bottomInfoLayout: prefs.bottomInfoLayout,
          onBottomInfoLayoutChanged: repo.setBottomInfoLayout,
          scrollInfoMode: prefs.scrollInfoMode,
          onScrollInfoModeChanged: repo.setScrollInfoMode,
          verticalScroll: prefs.verticalScroll,
          onVerticalScrollChanged: repo.setVerticalScroll,
          volumePaging: prefs.volumePaging,
          onVolumePagingChanged: repo.setVolumePaging,
          edgePaging: prefs.edgePaging,
          onEdgePagingChanged: repo.setEdgePaging,
          edgeLeftNext: prefs.edgeLeftNext,
          onEdgeLeftNextChanged: repo.setEdgeLeftNext,
          toolbarHideSeconds: prefs.toolbarHideSeconds,
          onToolbarHideSecondsChanged: repo.setToolbarHideSeconds,
          quickLookup: prefs.quickLookup,
          onQuickLookupChanged: repo.setQuickLookup,
          suppressShortLinks: prefs.suppressShortLinks,
          onSuppressShortLinksChanged: repo.setSuppressShortLinks,
        ),
        const SizedBox(height: 16),
        Card(
          child: SwitchListTile(
            title: const Text('删除术语或取消收藏时保留笔记'),
            subtitle: const Text('关闭后，删除术语或取消收藏会同步删除对应笔记'),
            value:
                (ref.watch(noteDeletePolicyProvider).asData?.value ??
                    NoteDeletePolicy.keep) ==
                NoteDeletePolicy.keep,
            onChanged: (keep) => ref.read(noteRepositoryProvider).setDeletePolicy(
              keep ? NoteDeletePolicy.keep : NoteDeletePolicy.cascade,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: SwitchListTile(
            title: const Text('高级模式'),
            subtitle: const Text('开启后在阅读器中显示段落编辑与智能断段修复等高级功能'),
            value: prefs.advancedMode,
            onChanged: repo.setAdvancedMode,
          ),
        ),
      ],
    );
  }

  Widget _layoutPanel(BuildContext context, ReaderPreferences prefs) {
    final repo = ref.read(bookRepositoryProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        TypographyControls(
          settings: prefs.typography,
          verticalScroll: prefs.verticalScroll,
          keepTranslationTogether: prefs.keepTranslationTogether,
          onChanged: repo.setTypography,
          onKeepTranslationTogetherChanged: repo.setKeepTranslationTogether,
        ),
      ],
    );
  }

  Widget _translationPanel(BuildContext context, ReaderPreferences prefs) {
    final repo = ref.read(bookRepositoryProvider);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        ReaderTranslationSettingsSection(
          translationMode: prefs.translationMode,
          onTranslationModeChanged: repo.setGlobalTranslationMode,
          translationQueueSize: prefs.translationQueueSize,
          onTranslationQueueSizeChanged: repo.setTranslationQueueSize,
          hideTranslations: prefs.hideTranslations,
          onHideTranslationsChanged: repo.setHideTranslations,
          doubleTapAction: prefs.doubleTapAction,
          onDoubleTapActionChanged: repo.setDoubleTapAction,
          translationBlockStyle: prefs.translationBlockStyle,
          onTranslationBlockStyleChanged: repo.setTranslationBlockStyle,
          translationTypography: prefs.translationTypography,
          onTranslationTypographyChanged: repo.setTranslationTypography,
          bodyFontSize: prefs.fontSize,
          bodyFontFamily: prefs.typography.fontFamily.fontFamily,
          bodyIndentEm:
              prefs.typography.firstLineIndentMode == FirstLineIndentMode.custom
                  ? prefs.typography.firstLineIndentEm
                  : prefs.typography.firstLineIndentFallbackEm,
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            tooltip: '刷新模型状态',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ),
        _Section(
          title: '词典设置',
          children: [
            const _KeyValueRow('内置词典', 'ECDICT 迷你库'),
            const _KeyValueRow('词条数', '57,841'),
            const Divider(height: 20),
            FutureBuilder<LookupTokenRulesStatus>(
              future: _tokenRulesStatus,
              builder: (context, snapshot) {
                final rulesStatus = snapshot.data;
                final parseError = rulesStatus?.parseError;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _KeyValueRow(
                      'Token 规则',
                      snapshot.connectionState == ConnectionState.waiting
                          ? '加载中…'
                          : parseError != null
                          ? '格式错误（已回退默认）'
                          : rulesStatus != null
                          ? '已加载 · ${rulesStatus.rules.totalRuleCount} 条'
                          : '默认规则',
                    ),
                    if (rulesStatus != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        rulesStatus.file.path,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                      if (parseError != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          parseError,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed:
                                _updatingRules ? null : _openTokenRulesEditor,
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('编辑模板'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _updatingRules
                                ? null
                                : () => _reloadTokenRules(showFeedback: true),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('重新加载'),
                          ),
                          OutlinedButton.icon(
                            onPressed:
                                _updatingRules ? null : _importTokenRules,
                            icon: const Icon(Icons.file_open_rounded),
                            label: const Text('导入替换'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: rulesStatus.file.path),
                              );
                              showAppToast(context, '路径已复制');
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: const Text('复制路径'),
                          ),
                          TextButton.icon(
                            onPressed:
                                _updatingRules ? null : _resetTokenRules,
                            icon: const Icon(Icons.restore_rounded),
                            label: const Text('恢复默认'),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      '控制查词弹窗内词性、缩写（如 i.e.）与单字母（a 不可点、r/s 可点）匹配规则；可直接用文件管理器编辑本地 JSON 文件或在上方编辑。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '本地模型',
          children: [
            FutureBuilder<ModelStatus>(
              future: _status,
              builder: (context, snapshot) {
                final status = snapshot.data;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const _KeyValueRow('模型', ModelManager.modelFileName),
                    const _KeyValueRow('量化', 'Q8_0 · 1.78 GiB'),
                    const _KeyValueRow('架构', 'hunyuan-dense · 32 层'),
                    const _KeyValueRow(
                      '运行时',
                      'llamadart 0.23.1 / llama.cpp',
                    ),
                    _KeyValueRow(
                      '状态',
                      snapshot.connectionState == ConnectionState.waiting
                          ? '检查中…'
                          : status?.exists == true
                          ? '已找到 · ${status!.sizeLabel}'
                          : '未找到',
                    ),
                    if (status != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        status.file.path,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: _importing ? null : _importModel,
                            icon: _importing
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.file_open_rounded),
                            label: Text(
                              _importing ? '导入中…' : '导入 GGUF 模型',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: status.file.path),
                              );
                              showAppToast(context, '路径已复制');
                            },
                            icon: const Icon(Icons.copy_rounded),
                            label: const Text('复制路径'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '开发期也可 adb push 到 /data/local/tmp/，应用会依次查找；模型不会打包进 APK。',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '注入预算（硬限制）',
          children: const [
            _KeyValueRow('世界书摘要', '≤ 1000 字符'),
            _KeyValueRow('章节上下文', '≤ 2000 字符'),
            _KeyValueRow('本段术语', '≤ 10 条'),
            _KeyValueRow('单条术语', '≤ 150 字符'),
            SizedBox(height: 8),
            Text('当前只启用术语注入；世界书与章节上下文后续接入。'),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '离线与隐私',
          children: const [
            Text('默认不发起外部网络请求，不使用付费 API，不需要 API Key。'),
            SizedBox(height: 6),
            Text('原始 EPUB 不被改写；标注/译文/术语写入独立数据库。'),
          ],
        ),
        const SizedBox(height: 16),
        _Section(
          title: '许可证',
          children: const [
            _KeyValueRow('Flutter', 'BSD-3-Clause'),
            _KeyValueRow('llamadart', 'MIT'),
            _KeyValueRow('llama.cpp', 'MIT'),
            _KeyValueRow('Hy-MT3', 'Apache-2.0'),
            _KeyValueRow('hyph_en_US', 'BSD-style (TeX / LibreOffice)'),
          ],
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
