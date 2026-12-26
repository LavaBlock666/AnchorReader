import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/compact_option_row.dart';
import '../../data/services/dictionary/dictionary_service.dart';
import '../../data/services/translation/llama_translation_engine.dart';
import '../../data/services/dictionary/lookup_token_rules_store.dart';
import '../../data/services/translation/model_manager.dart';
import '../../data/services/system/system_status_service.dart';
import '../../domain/notes/unified_note.dart';
import '../../domain/reader/typography/font_config.dart';
import '../../domain/reader/interaction/lookup_menu.dart';
import '../../domain/reader/typography/reader_preferences.dart';
import '../../domain/reader/translation/translation_block_style.dart';
import '../../domain/reader/translation/translation_typography.dart';
import '../../domain/reader/typography/typography_settings.dart';
import '../../domain/theme/app_theme_config.dart';
import '../../domain/translation/model_profile.dart';
import '../../domain/translation/model_runtime_config.dart';
import '../favorites/lookup_menu_settings_page.dart';
import 'custom_theme_editor_page.dart';
import 'font_picker_widgets.dart';
import 'lookup_token_rules_editor_page.dart';
import 'prompt_template_editor_page.dart';
import 'reader_settings_widgets.dart';
import 'translation_debug_log_page.dart';
import 'typography_controls.dart';

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage>
    with TickerProviderStateMixin {
  static const List<String> _settingsTabs = <String>['阅读', '排版', '翻译', '高级'];

  Future<ModelStatus>? _status;
  Future<List<LocalModelEntry>>? _localModels;
  Future<LookupTokenRulesStatus>? _tokenRulesStatus;
  Future<ThermalSnapshot>? _thermalStatus;
  Future<int>? _dictEntryCount;
  final Set<int> _builtTabs = <int>{};
  late final AnimationController _deferMountController;
  late final AnimationController _panelFadeController;
  String _activeModelKey = ModelManager.modelFileName;
  bool _importing = false;
  bool _updatingRules = false;
  bool _updatingDict = false;
  bool _togglingModel = false;
  bool _exportingData = false;
  int _section = 0;

  @override
  void initState() {
    super.initState();
    // Defer heavy tab body mounting past the opening transition/TabBar slide
    // so home-page slide-in and TabBar indicator animations stay smooth.
    _panelFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
      value: 1.0,
    );
    _deferMountController = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.embedded ? 90 : 32),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          if (_builtTabs.contains(_section)) return;
          setState(() {
            _builtTabs.add(_section);
            if (_section == 2) {
              _ensureTranslationTabLoaded();
            } else if (_section == 3) {
              _ensureAdvancedTabLoaded();
            }
          });
          _panelFadeController.forward(from: 0.0);
        }
      });
    _deferMountController.forward(from: 0.0);
  }

  @override
  void dispose() {
    _deferMountController.dispose();
    _panelFadeController.dispose();
    super.dispose();
  }

  void _ensureTranslationTabLoaded() {
    if (_status == null) {
      _status = ref.read(modelManagerProvider).status();
      unawaited(_syncActiveModelKey(_status!));
    }
    _localModels ??= ref.read(modelManagerProvider).listModels();
    _thermalStatus ??=
        ref.read(translationServiceProvider).readThermalStatus();
  }

  void _ensureAdvancedTabLoaded() {
    _tokenRulesStatus ??= ref.read(lookupTokenRulesStoreProvider).load();
    if (_dictEntryCount == null) {
      final dictService = ref.read(dictionaryServiceProvider);
      _dictEntryCount =
          dictService.ensureReady().then((_) => dictService.entryCount);
    }
  }

  void _selectSection(int section) {
    if (section == _section) return;
    setState(() => _section = section);
    if (_builtTabs.contains(section)) {
      _deferMountController.stop();
      _panelFadeController.forward(from: 0.0);
    } else {
      _deferMountController.forward(from: 0.0);
    }
  }

  Future<void> _openPromptTemplateEditorFromSettings(
    ReaderPreferences prefs,
  ) async {
    final repo = ref.read(bookRepositoryProvider);
    final modelKey = _activeModelKey;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PromptTemplateEditorPage(
          initialTemplate:
              prefs.translationOptions.promptTemplateForModel(modelKey),
          modelName: modelKey,
          onSave: (template) async {
            await repo.setTranslationOptions(
              prefs.translationOptions.withPromptTemplateForModel(
                modelKey,
                template,
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _syncActiveModelKey(Future<ModelStatus> future) async {
    try {
      final status = await future;
      if (!mounted) return;
      final resolved = ModelManager.modelKeyFromPath(
        status.exists ? status.file.path : null,
      );
      if (resolved != _activeModelKey) {
        setState(() => _activeModelKey = resolved);
      }
    } catch (_) {}
  }

  void _refresh() {
    setState(() {
      _status = ref.read(modelManagerProvider).status();
      _localModels = ref.read(modelManagerProvider).listModels();
      unawaited(_syncActiveModelKey(_status!));
      _tokenRulesStatus =
          ref.read(lookupTokenRulesStoreProvider).load(forceReload: true);
      _thermalStatus =
          ref.read(translationServiceProvider).readThermalStatus(force: true);
    });
  }

  Future<void> _loadOrUnloadModel(LlamaEngineState state) async {
    if (_togglingModel) return;
    setState(() => _togglingModel = true);
    final service = ref.read(translationServiceProvider);
    try {
      if (state == LlamaEngineState.loaded) {
        await service.unloadModel();
        if (mounted) showAppToast(context, '已释放本地模型内存');
      } else {
        await service.loadModelNow();
        if (mounted) {
          final st = service.engine.status;
          showAppToast(
            context,
            st.fallbackNote ?? '本地模型已加载（${st.backendLabel}）',
          );
        }
      }
      _refresh();
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '操作失败：$error');
    } finally {
      if (mounted) setState(() => _togglingModel = false);
    }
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

  Future<void> _importDictionary() async {
    if (_updatingDict) return;
    setState(() => _updatingDict = true);
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      if (!mounted || picked.isEmpty) return;
      final first = picked.first;
      final filePath = first.path;
      if (filePath == null || filePath.trim().isEmpty) return;
      final fileName = first.name;
      final isDbFile = fileName.toLowerCase().endsWith('.db') ||
          filePath.toLowerCase().endsWith('.db');
      if (!isDbFile) {
        showAppToast(context, '请选择 SQLite 词典文件（.db）');
        return;
      }
      final service = ref.read(dictionaryServiceProvider);
      final info = await service.importCustomDictionary(
        File(filePath),
        displayName: fileName,
      );
      if (!mounted) return;
      setState(() => _dictEntryCount = Future<int>.value(info.entryCount));
      showAppToast(
        context,
        '已导入自定义词典（${_formatIntWithCommas(info.entryCount)} 条）',
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '词典导入失败：$error');
    } finally {
      if (mounted) setState(() => _updatingDict = false);
    }
  }

  Future<void> _restoreBuiltInDictionary() async {
    if (_updatingDict) return;
    setState(() => _updatingDict = true);
    try {
      final service = ref.read(dictionaryServiceProvider);
      final info = await service.restoreBuiltInDictionary();
      if (!mounted) return;
      setState(() => _dictEntryCount = Future<int>.value(info.entryCount));
      showAppToast(
        context,
        '已恢复内置词典（${_formatIntWithCommas(info.entryCount)} 条）',
      );
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '恢复内置词典失败：$error');
    } finally {
      if (mounted) setState(() => _updatingDict = false);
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
      await ref.read(translationServiceProvider).notifyModelChanged();
      if (!mounted) return;
      _refresh();
      showAppToast(context, '模型已导入并切换：${ModelManager.modelKeyFromPath(file.path)}');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '模型导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _switchModel(LocalModelEntry entry) async {
    if (entry.isActive || _togglingModel) return;
    setState(() => _togglingModel = true);
    try {
      await ref.read(modelManagerProvider).selectModel(entry.file);
      await ref.read(translationServiceProvider).notifyModelChanged();
      if (!mounted) return;
      _refresh();
      showAppToast(context, '已切换至模型：${entry.key}');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '切换模型失败：$error');
    } finally {
      if (mounted) setState(() => _togglingModel = false);
    }
  }

  Future<void> _deleteModel(LocalModelEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除本地模型'),
        content: Text('确定删除 ${entry.key}（${entry.sizeLabel}）吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(modelManagerProvider).deleteModel(entry.file);
      if (entry.isActive) {
        await ref.read(translationServiceProvider).notifyModelChanged();
      }
      if (!mounted) return;
      _refresh();
      showAppToast(context, '已删除模型：${entry.key}');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '删除模型失败：$error');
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
          ReaderSettingsSegmentedBar(
            labels: _settingsTabs,
            selected: _section,
            onChanged: _selectSection,
          ),
          Expanded(
            child: FadeTransition(
              opacity: _panelFadeController,
              child: IndexedStack(
                index: _section,
                children: [
                  _builtTabs.contains(0)
                      ? _readingPanel(context, prefs)
                      : const SizedBox.shrink(),
                  _builtTabs.contains(1)
                      ? _typographyPanel(context, prefs)
                      : const SizedBox.shrink(),
                  _builtTabs.contains(2)
                      ? _translationPanel(context, prefs)
                      : const SizedBox.shrink(),
                  _builtTabs.contains(3)
                      ? _advancedPanel(context, prefs)
                      : const SizedBox.shrink(),
                ],
              ),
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
          showBodyFontControls: false,
          themeId: prefs.themeId,
          onThemeChanged: repo.setThemeId,
          customTheme: prefs.customTheme,
          onEditCustomTheme: () => _openCustomThemeEditor(prefs),
          uiFontId: prefs.uiFontId,
          onUiFontChanged: repo.setUiFontId,
          customFonts: prefs.customFonts,
          onManageCustomFonts: () => showCustomFontManagerDialog(
            context,
            customFontService: ref.read(customFontServiceProvider),
          ),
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
          defaultHighlightColor: prefs.defaultHighlightColor,
          onDefaultHighlightColorChanged: repo.setDefaultHighlightColor,
        ),
      ],
    );
  }

  Widget _typographyPanel(BuildContext context, ReaderPreferences prefs) {
    final repo = ref.read(bookRepositoryProvider);
    final bodyFontFamily = AppFontCatalog.resolveBodyFontFamily(
      prefs.typography.fontId,
      prefs.uiFontId,
      prefs.customFonts,
    );
    final bodyIndentEm =
        prefs.typography.firstLineIndentMode == FirstLineIndentMode.custom
            ? prefs.typography.firstLineIndentEm
            : prefs.typography.firstLineIndentFallbackEm;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        ReaderBodyFontSection(
          showHeader: true,
          uiFontId: prefs.uiFontId,
          typography: prefs.typography,
          onTypographyChanged: repo.setTypography,
          fontSize: prefs.fontSize,
          onFontSizeChanged: repo.setFontSize,
          customFonts: prefs.customFonts,
          onManageCustomFonts: () => showCustomFontManagerDialog(
            context,
            customFontService: ref.read(customFontServiceProvider),
          ),
        ),
        TypographyControls(
          settings: prefs.typography,
          verticalScroll: prefs.verticalScroll,
          keepTranslationTogether: prefs.keepTranslationTogether,
          onChanged: repo.setTypography,
          onKeepTranslationTogetherChanged: repo.setKeepTranslationTogether,
        ),
        const SizedBox(height: 8),
        _TranslationTypographyCardSection(
          translationBlockStyle: prefs.translationBlockStyle,
          onTranslationBlockStyleChanged: repo.setTranslationBlockStyle,
          translationTypography: prefs.translationTypography,
          onTranslationTypographyChanged: repo.setTranslationTypography,
          bodyFontSize: prefs.fontSize,
          bodyFontFamily: bodyFontFamily,
          bodyFontId: prefs.typography.fontId,
          uiFontId: prefs.uiFontId,
          customFonts: prefs.customFonts,
          bodyIndentEm: bodyIndentEm,
          onManageCustomFonts: () => showCustomFontManagerDialog(
            context,
            customFontService: ref.read(customFontServiceProvider),
          ),
        ),
      ],
    );
  }

  Widget _translationPanel(BuildContext context, ReaderPreferences prefs) {
    final repo = ref.read(bookRepositoryProvider);
    _ensureTranslationTabLoaded();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        ReaderTranslationSettingsSection(
          showDisplayAndFormat: false,
          advancedMode: prefs.advancedMode,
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
          translationOptions: prefs.translationOptions,
          activeModelKey: _activeModelKey,
          onTranslationOptionsChanged: repo.setTranslationOptions,
          bodyFontSize: prefs.fontSize,
          bodyFontFamily: AppFontCatalog.resolveBodyFontFamily(
            prefs.typography.fontId,
            prefs.uiFontId,
            prefs.customFonts,
          ),
          bodyFontId: prefs.typography.fontId,
          uiFontId: prefs.uiFontId,
          customFonts: prefs.customFonts,
          onManageCustomFonts: () => showCustomFontManagerDialog(
            context,
            customFontService: ref.read(customFontServiceProvider),
          ),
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
        _ModelRuntimeSection(
          config: prefs.modelRuntimeConfig,
          advancedMode: prefs.advancedMode,
          onChanged: (next) => repo.setModelRuntimeConfig(next),
          onPresetSelected: (preset) =>
              repo.applyModelPerformancePreset(preset),
        ),
        const SizedBox(height: 16),
        _Section(
          title: '本地模型',
          children: [
            ValueListenableBuilder<LlamaEngineStatus>(
              valueListenable:
                  ref.watch(translationServiceProvider).engineStatusListenable,
              builder: (context, engineStatus, _) {
                return FutureBuilder<ModelStatus>(
                  future: _status,
                  builder: (context, snapshot) {
                    final status = snapshot.data;
                    final isLoaded = engineStatus.state == LlamaEngineState.loaded;
                    final isLoading =
                        engineStatus.state == LlamaEngineState.loading;
                    final activeFamilyOverride = prefs.translationOptions
                        .familyOverrideForModel(_activeModelKey);
                    final activeProfile = ModelProfile.resolve(
                      modelKey: _activeModelKey,
                      familyOverride: activeFamilyOverride,
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _KeyValueRow('当前模型', _activeModelKey),
                        _KeyValueRow(
                          '模型适配',
                          activeFamilyOverride == null
                              ? '${activeProfile.family.label}（自动）'
                              : '${activeProfile.family.label}（手动）',
                        ),
                        const _KeyValueRow(
                          '运行时',
                          'llamadart 0.23.1 / llama.cpp',
                        ),
                        _KeyValueRow(
                          '文件状态',
                          snapshot.connectionState == ConnectionState.waiting &&
                                  status == null
                              ? '检查中…'
                              : status?.exists == true
                              ? '已找到 · ${status!.sizeLabel}'
                              : '未找到',
                        ),
                        _KeyValueRow('运行状态', engineStatus.displayLabel),
                        FutureBuilder<List<LocalModelEntry>>(
                          future: _localModels,
                          builder: (context, listSnap) {
                            final models = listSnap.data ?? const <LocalModelEntry>[];
                            if (models.length <= 1) {
                              return const SizedBox.shrink();
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Divider(height: 20),
                                Text(
                                  '已发现本地模型（点击切换，按模型自动隔离译文缓存）',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 6),
                                for (final m in models)
                                  ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    leading: Icon(
                                      m.isActive
                                          ? Icons.radio_button_checked_rounded
                                          : Icons.radio_button_off_rounded,
                                      size: 20,
                                      color: m.isActive
                                          ? Theme.of(context).colorScheme.primary
                                          : null,
                                    ),
                                    title: Text(
                                      m.key,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${m.sizeLabel} · ${m.detectedFamily.label}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                    onTap: m.isActive
                                        ? null
                                        : () => unawaited(_switchModel(m)),
                                    trailing: m.isAppManaged && !m.isActive
                                        ? IconButton(
                                            tooltip: '删除模型',
                                            icon: const Icon(
                                              Icons.delete_outline_rounded,
                                              size: 18,
                                            ),
                                            onPressed: () =>
                                                unawaited(_deleteModel(m)),
                                          )
                                        : null,
                                  ),
                              ],
                            );
                          },
                        ),
                        if (prefs.advancedMode) ...[
                          const Divider(height: 20),
                          const Text('模型家族适配（高级）'),
                          const SizedBox(height: 6),
                          CompactOptionRow<String>(
                            items: const [
                              CompactOptionItem(value: 'auto', label: '自动'),
                              CompactOptionItem(value: 'hy_mt', label: 'Hy-MT3'),
                              CompactOptionItem(
                                value: 'general_chat',
                                label: '通用指令',
                              ),
                              CompactOptionItem(value: 'sakura', label: 'Sakura'),
                            ],
                            selectedValue: activeFamilyOverride?.id ?? 'auto',
                            onSelected: (val) => unawaited(
                              repo.setTranslationOptions(
                                prefs.translationOptions
                                    .withFamilyOverrideForModel(
                                      _activeModelKey,
                                      val == 'auto'
                                          ? null
                                          : ModelFamily.tryFromId(val),
                                    ),
                              ),
                            ),
                          ),
                        ],
                        FutureBuilder<ThermalSnapshot>(
                          future: _thermalStatus,
                          builder: (context, thermalSnap) {
                            final thermal = thermalSnap.data;
                            if (thermal == null) return const SizedBox.shrink();
                            return _KeyValueRow('设备温控', thermal.displayLabel);
                          },
                        ),
                        if (engineStatus.fallbackNote != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            engineStatus.fallbackNote!,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: Theme.of(context).colorScheme.tertiary,
                            ),
                          ),
                        ],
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
                                onPressed: _togglingModel ||
                                        isLoading ||
                                        !status.exists
                                    ? null
                                    : () => unawaited(
                                          _loadOrUnloadModel(
                                            engineStatus.state,
                                          ),
                                        ),
                                icon: Icon(
                                  isLoaded
                                      ? Icons.memory_rounded
                                      : Icons.play_circle_outline_rounded,
                                ),
                                label: Text(
                                  _togglingModel || isLoading
                                      ? '处理中…'
                                      : isLoaded
                                      ? '释放内存'
                                      : '加载模型',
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
                              if (prefs.advancedMode) ...[
                                OutlinedButton.icon(
                                  onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => TranslationDebugLogPage(
                                        debugLog: ref
                                            .read(translationServiceProvider)
                                            .debugLog,
                                        onOpenPromptTemplate: () => unawaited(
                                          _openPromptTemplateEditorFromSettings(
                                            prefs,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  icon: const Icon(Icons.bug_report_outlined),
                                  label: const Text('翻译调试记录'),
                                ),
                              ],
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
                );
              },
            ),
          ],
        ),
        if (prefs.advancedMode) ...[
          const SizedBox(height: 16),
          _Section(
            title: '注入预算（硬限制）',
            children: [
              const _KeyValueRow('世界书上限', '≤ 1000 字符'),
              _KeyValueRow(
                '滑动上下文',
                prefs.translationOptions.slidingContextEnabled
                    ? '仅原文 · ≤ 800 字符（${prefs.translationOptions.slidingContextSentences} 句）'
                    : '已关闭',
              ),
              _KeyValueRow(
                '单句术语上限',
                '≤ ${prefs.translationOptions.maxTermsPerSentence} 条（内置默认）',
              ),
              const _KeyValueRow('单条术语', '≤ 220 字符'),
              const SizedBox(height: 8),
              const Text('按需注入世界书、匹配术语与前文参考；世界书固定置于提示词顶部以复用本地 KV Prefix Cache。'),
            ],
          ),
        ],
      ],
    );
  }

  Widget _advancedPanel(BuildContext context, ReaderPreferences prefs) {
    final repo = ref.read(bookRepositoryProvider);
    _ensureAdvancedTabLoaded();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
      children: [
        Card(
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('高级模式'),
                subtitle: const Text('开启后显示段落编辑、智能断段修复、翻译调试记录与数据导出'),
                value: prefs.advancedMode,
                onChanged: repo.setAdvancedMode,
              ),
              if (prefs.advancedMode) ...[
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('翻译调试'),
                  subtitle: const Text('开启后在已翻译段落右上角显示调试记录快捷按钮'),
                  value: prefs.translationDebugButton,
                  onChanged: repo.setTranslationDebugButton,
                ),
              ],
            ],
          ),
        ),
        if (prefs.advancedMode) ...[
          const SizedBox(height: 16),
          _Section(
            title: '开发与数据导出',
            children: [
              const Text(
                '打包全部本地数据（数据库、书架 EPUB 副本、封面、修订层、分词与基准文件，自动排除本地大模型与词典文件）为单个 ZIP，仅供开发调试使用。',
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _exportingData ? null : _exportAllAppData,
                icon: _exportingData
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.archive_outlined),
                label: Text(
                  _exportingData ? '正在打包…' : '导出全部应用数据（ZIP）',
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        _Section(
          title: '词典与查词规则',
          children: [
            ValueListenableBuilder<DictionaryInfo?>(
              valueListenable: ref.watch(dictionaryServiceProvider).infoListenable,
              builder: (context, dictInfo, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _KeyValueRow(
                      '当前词典',
                      dictInfo?.sourceLabel ?? '内置词典（ECDICT 迷你库）',
                    ),
                    FutureBuilder<int>(
                      future: _dictEntryCount,
                      builder: (context, snapshot) {
                        final countVal = dictInfo?.entryCount ?? snapshot.data;
                        final label = countVal != null
                            ? _formatIntWithCommas(countVal)
                            : (snapshot.hasError ? '读取失败' : '加载中…');
                        return _KeyValueRow('词条数', label);
                      },
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _updatingDict ? null : _importDictionary,
                          icon: _updatingDict
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.file_open_rounded),
                          label: Text(
                            _updatingDict ? '校验导入中…' : '导入词典 (.db)',
                          ),
                        ),
                        if (dictInfo?.isCustom == true)
                          TextButton.icon(
                            onPressed: _updatingDict
                                ? null
                                : _restoreBuiltInDictionary,
                            icon: const Icon(Icons.restore_rounded),
                            label: const Text('恢复内置词典'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '支持导入同 ECDICT 迷你库结构的预编译 SQLite `.db` 文件，存于独立目录 user_dict/，校验通过后即时生效；全量 ZIP 备份默认排除词典文件。',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                );
              },
            ),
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
                    const Divider(height: 24),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('查词窗口设置'),
                      subtitle: Text(
                        '排序、显隐与默认展开前 ${prefs.lookupMenus.defaultExpanded} 项',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        final next = await Navigator.of(context)
                            .push<LookupMenuConfig>(
                          MaterialPageRoute<LookupMenuConfig>(
                            builder: (_) => LookupMenuSettingsPage(
                              initial: prefs.lookupMenus,
                            ),
                          ),
                        );
                        if (next == null) return;
                        await repo.setLookupMenuConfig(next);
                        if (context.mounted) {
                          showAppToast(context, '已保存查词窗口设置');
                        }
                      },
                    ),
                  ],
                );
              },
            ),
          ],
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

  String _formatArchiveSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _exportAllAppData() async {
    if (_exportingData) return;
    setState(() => _exportingData = true);
    try {
      final result = await ref
          .read(appDataExportServiceProvider)
          .buildArchive();
      String? savedLocation;
      try {
        final savedUri = await FilePicker.saveFile(
          dialogTitle: '导出全部应用数据',
          fileName: result.suggestedFileName,
          bytes: result.zipBytes,
          mimeType: 'application/zip',
        );
        savedLocation = savedUri?.toString();
      } catch (_) {
        savedLocation = null;
      }

      if (savedLocation == null) {
        final fallbackBase =
            await getExternalStorageDirectory() ??
            await getApplicationDocumentsDirectory();
        final outDir = Directory('${fallbackBase.path}/exports');
        await outDir.create(recursive: true);
        final outFile = File('${outDir.path}/${result.suggestedFileName}');
        await outFile.writeAsBytes(result.zipBytes, flush: true);
        savedLocation = outFile.path;
      }

      if (!mounted) return;
      final sizeLabel = _formatArchiveSize(result.totalBytes);
      showAppToast(context, '已导出 ${result.fileCount} 个文件（$sizeLabel）');
      if (savedLocation.startsWith('/') || savedLocation.contains(':\\')) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('数据导出完成'),
            content: SelectableText(
              '共打包 ${result.fileCount} 个文件（$sizeLabel）：\n$savedLocation',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: savedLocation!));
                  Navigator.of(ctx).pop();
                  showAppToast(context, '已复制导出路径');
                },
                child: const Text('复制路径'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('完成'),
              ),
            ],
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        showAppToast(context, '导出失败：$error');
      }
    } finally {
      if (mounted) {
        setState(() => _exportingData = false);
      }
    }
  }
}

/// 排版分栏内的「译文排版与斜体区别」复用卡片，直接委托 [ReaderTranslationSettingsSection]
/// 里的样式/字体/斜体控件以避免重复逻辑。
class _TranslationTypographyCardSection extends StatelessWidget {
  const _TranslationTypographyCardSection({
    required this.translationBlockStyle,
    required this.onTranslationBlockStyleChanged,
    required this.translationTypography,
    required this.onTranslationTypographyChanged,
    required this.bodyFontSize,
    required this.bodyFontFamily,
    required this.bodyFontId,
    required this.uiFontId,
    required this.customFonts,
    required this.bodyIndentEm,
    required this.onManageCustomFonts,
  });

  final TranslationBlockStyle translationBlockStyle;
  final ValueChanged<TranslationBlockStyle> onTranslationBlockStyleChanged;
  final TranslationTypographyConfig translationTypography;
  final ValueChanged<TranslationTypographyConfig> onTranslationTypographyChanged;
  final double bodyFontSize;
  final String? bodyFontFamily;
  final String bodyFontId;
  final String uiFontId;
  final List<CustomFontEntry> customFonts;
  final double bodyIndentEm;
  final VoidCallback onManageCustomFonts;

  @override
  Widget build(BuildContext context) {
    return ReaderTranslationSettingsSection(
      showModeAndRange: false,
      showDisplayAndFormat: true,
      translationMode: false,
      onTranslationModeChanged: (_) {},
      hideTranslations: false,
      onHideTranslationsChanged: (_) {},
      doubleTapAction: 'translate',
      onDoubleTapActionChanged: (_) {},
      translationBlockStyle: translationBlockStyle,
      onTranslationBlockStyleChanged: onTranslationBlockStyleChanged,
      translationTypography: translationTypography,
      onTranslationTypographyChanged: onTranslationTypographyChanged,
      bodyFontSize: bodyFontSize,
      bodyFontFamily: bodyFontFamily,
      bodyFontId: bodyFontId,
      uiFontId: uiFontId,
      customFonts: customFonts,
      onManageCustomFonts: onManageCustomFonts,
      bodyIndentEm: bodyIndentEm,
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

class _ModelRuntimeSection extends StatelessWidget {
  const _ModelRuntimeSection({
    required this.config,
    required this.advancedMode,
    required this.onChanged,
    required this.onPresetSelected,
  });

  final ModelRuntimeConfig config;
  final bool advancedMode;
  final ValueChanged<ModelRuntimeConfig> onChanged;
  final ValueChanged<TranslationPerformancePreset> onPresetSelected;

  @override
  Widget build(BuildContext context) {
    final cfg = config;
    final theme = Theme.of(context);
    return _Section(
      title: '模型与温控',
      children: [
        Row(
          children: [
            const Text('性能档位'),
            if (cfg.preset == TranslationPerformancePreset.custom) ...[
              const SizedBox(width: 8),
              Text(
                '当前为自定义参数',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 6),
        CompactOptionRow<TranslationPerformancePreset>(
          items: const [
            CompactOptionItem(
              value: TranslationPerformancePreset.powerSaver,
              label: '低温省电',
            ),
            CompactOptionItem(
              value: TranslationPerformancePreset.balanced,
              label: '均衡',
            ),
            CompactOptionItem(
              value: TranslationPerformancePreset.performance,
              label: '性能优先',
            ),
          ],
          selectedValue: cfg.preset,
          onSelected: onPresetSelected,
        ),
        const SizedBox(height: 8),
        Text(
          'Context：${cfg.contextSize} · FlashAttention：${cfg.effectiveFlashAttention ? '开' : '关'} · KV：${cfg.kvCacheQuantized ? 'Q8_0' : 'F16'}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (advancedMode) ...[
          const Divider(height: 20),
          const Text('上下文长度（Context Size）'),
          const SizedBox(height: 6),
          CompactOptionRow<int>(
            items: [
              for (final size in ModelRuntimeConfig.contextChoices)
                CompactOptionItem(value: size, label: '$size'),
            ],
            selectedValue: cfg.contextSize,
            onSelected: (size) => onChanged(
              cfg.copyWith(
                preset: TranslationPerformancePreset.custom,
                contextSize: size,
              ),
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('实验性 Vulkan GPU 卸载'),
            subtitle: const Text('仅部分驱动支持；高通等不兼容设备将自动回退 CPU'),
            value: cfg.experimentalVulkanGpu,
            onChanged: (v) =>
                onChanged(cfg.copyWith(experimentalVulkanGpu: v)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('过热保护'),
            subtitle: const Text('轻度升温加倍冷却，严重过热暂停自动预译（仍可手动翻译）'),
            value: cfg.thermalProtection,
            onChanged: (v) =>
                onChanged(cfg.copyWith(thermalProtection: v)),
          ),
        ],
        const Divider(height: 20),
        const Text('模型加载时机'),
        const SizedBox(height: 6),
        CompactOptionRow<ModelLoadPolicy>(
          items: [
            for (final p in ModelLoadPolicy.values)
              CompactOptionItem(value: p, label: p.label),
          ],
          selectedValue: cfg.loadPolicy,
          onSelected: (p) => onChanged(cfg.copyWith(loadPolicy: p)),
        ),
        const SizedBox(height: 12),
        const Text('退出阅读页内存策略'),
        const SizedBox(height: 6),
        CompactOptionRow<ModelUnloadPolicy>(
          items: [
            for (final p in ModelUnloadPolicy.values)
              CompactOptionItem(value: p, label: p.label),
          ],
          selectedValue: cfg.unloadPolicy,
          onSelected: (p) => onChanged(cfg.copyWith(unloadPolicy: p)),
        ),
      ],
    );
  }
}

String _formatIntWithCommas(int value) {
  final str = value.toString();
  final buf = StringBuffer();
  for (var i = 0; i < str.length; i++) {
    if (i > 0 && (str.length - i) % 3 == 0) {
      buf.write(',');
    }
    buf.write(str[i]);
  }
  return buf.toString();
}
