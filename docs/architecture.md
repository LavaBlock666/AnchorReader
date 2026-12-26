# AnchorReader 架构与模块地图

本文档说明项目的分层结构、每个目录与核心模块的职责与用法、依赖方向与文件放置规范。涉及具体字段、SQL 表结构与线格式协议时，请查阅 [contracts.md](contracts.md)。

---

## 一、分层依赖图

```mermaid
flowchart TB
  subgraph UI["展示层 (lib/features + lib/app)"]
    App["lib/app (入口 / 主题 / Providers)"]
    Feat["lib/features (library / reader / glossary / favorites / settings / translation)"]
  end

  subgraph Data["数据与服务层 (lib/data + lib/core)"]
    Repo["lib/data/repositories (10 个仓库)"]
    Svc["lib/data/services ({translation, epub, dictionary, system})"]
    DB["lib/core/db (Drift SQLite v13, 14 张表)"]
    CoreW["lib/core/widgets (SmoothScrollBehavior 等通用组件)"]
  end

  subgraph Domain["领域层 (lib/domain — 纯 Dart 优先)"]
    DReader["reader/{epub, typography, navigation, interaction, translation}"]
    DTrans["translation/ (Prompt / 拆句 / 角括号标记 / 后处理 / 配置)"]
    DGloss["glossary/ (术语模型 / 匹配 / CSV & XLSX 编解码)"]
    DOther["library/ · notes/ · theme/"]
  end

  subgraph Tooling["本地调试工具 (tool/)"]
    Play["tool/playground + run_playground.ps1"]
  end

  Feat --> App
  Feat --> Repo
  Feat --> Svc
  Feat --> CoreW
  Repo --> DB
  Svc --> DB
  Svc --> DReader
  Svc --> DTrans
  Svc --> DGloss
  Play --> DTrans
  Play --> DGloss
```

**核心边界规则**：
- `lib/domain/translation/` 与 `lib/domain/glossary/` 的核心配置、Prompt、标记与 XLSX 编解码保持**纯 Dart（无 `package:flutter` 依赖）**，确保 App 与 `tool/playground/` 共用同一份源码，杜绝参数漂移。
- 涉及 `lib/data/services/` 与 `lib/domain/reader/` 的新文件必须放入职责子目录，不留旧路径空壳转发文件。

---

## 二、源码模块索引（`lib/`）

### 2.1 应用入口与核心基础设施
| 目录 | 职责与核心文件 | 典型用法 |
|---|---|---|
| `lib/app/` | `app.dart`（`MaterialApp` + `AnchorScrollBehavior`）、`palette.dart`（调色板常量）、`providers.dart`（Riverpod 全局注入）、`theme.dart` | 全局路由、主题切换、依赖装配 |
| `lib/core/db/` | `tables.dart`（14 张 Drift 表定义）、`app_database.dart`（`schemaVersion = 13` 迁移）、`app_database.g.dart`（生成代码） | 增改表后执行 `dart run build_runner build` |
| `lib/core/widgets/` | `app_section_tab_bar.dart`、`app_segmented_button.dart`、`app_toast.dart`、`compact_option_row.dart`、`fixed_viewport.dart`、`keyboard_inset_padding.dart`、`smooth_scroll_behavior.dart`（7 个通用组件） | 全应用统一分栏、胶囊选项、轻量提示、键盘局部避让与防抖滚动 |

### 2.2 数据层（`lib/data/`）
| 目录 | 职责与核心文件 | 典型用法 |
|---|---|---|
| `lib/data/models/` | `shelf_book.dart`（书架视图聚合模型） | 书架列表与仓库映射 |
| `lib/data/repositories/` | `book_repository.dart`、`glossary_repository.dart`、`translation_repository.dart`、`reader_annotation_repository.dart`、`note_repository.dart`、`word_favorites_repository.dart`、`worldbook_repository.dart`、`translation_preferences_repository.dart`、`post_replace_repository.dart`、`book_edit_overlay_store.dart` | 封装 Drift CRUD 与 JSON 持久化 |
| `lib/data/services/translation/` | `llama_translation_engine.dart`（`llamadart` 加载/Vulkan 回退 CPU、`translateWithProfile`）、`model_manager.dart`（本地多 `.gguf` 扫描/保留文件名导入/切换/删除）、`model_benchmark_service.dart`、`translation_queue.dart`、`translation_service.dart`（按句规划、缓存、KV 前缀、调试环形缓冲、滚动让步、`ModelProfile` 适配） | 阅读页翻译与多模型管理 |
| `lib/data/services/epub/` | `book_import_service.dart`、`epub_parser_service.dart`、`epub_document_cache.dart`（L1/L2 缓存）、`epub_patch_exporter.dart` | 导入 EPUB、解析章节、导出修订 EPUB |
| `lib/data/services/dictionary/` | `dictionary_service.dart`（内置/自定义 SQLite `.db` 管理与后台 Isolate 校验）、`lookup_token_rules_store.dart` | 查词与自定义词典导入/恢复 |
| `lib/data/services/system/` | `app_data_export_service.dart`（全量 ZIP 备份，排除 `models/`、`dict/`、`user_dict/`）、`custom_font_service.dart`、`launch_theme_sync.dart`、`system_status_service.dart`（温控/内存） | 系统集成、字体导入与数据备份 |

### 2.3 领域层（`lib/domain/`）
| 目录 | 职责与核心文件 |
|---|---|
| `lib/domain/reader/epub/` | `epub_document.dart`、`toc_helper.dart`（逻辑章节解析）、`editor_chapters.dart`、`book_edit_overlay.dart`（书内修订层）、`paragraph_repair.dart`（自动断段修复）、`inline_link_filter.dart` |
| `lib/domain/reader/typography/` | `typography_settings.dart`、`block_typography.dart`、`font_config.dart`（字族/译文斜体对比与衬线正体加粗开关）、`first_line_indent.dart`、`hyphenator.dart`、`forced_hyphenation.dart`、`visible_hyphenation.dart`、`image_layout.dart`、`reader_display_config.dart`、`reader_preferences.dart` |
| `lib/domain/reader/navigation/` | `reading_locator.dart`、`book_quick_jump.dart`、`book_search.dart`（双向最近命中）、`reader_annotations.dart`（含未定位高亮标记）、`reading_notes_codec.dart`（纯 Dart 4 行纯文本阅读笔记编解码）、`bookmark_target.dart`、`annotation_remap.dart`（高亮/书签重映射与导入笔记全书定位）、`scroll_chapter_progress.dart`、`scroll_jitter_filter.dart`、`scroll_stability.dart` |
| `lib/domain/reader/interaction/` | `reader_interaction.dart`、`reader_tap_hit.dart`、`text_selection_range.dart`、`lookup_menu.dart`、`lookup_token_rules.dart`、`non_paragraph_lookup.dart` |
| `lib/domain/reader/translation/` | `auto_translate_scope.dart`、`translation_block_style.dart`、`translation_remap.dart`、`translation_rich_text.dart`（局部标签 + 术语高亮 + 启发式兜底）、`translation_typography.dart` |
| `lib/domain/translation/` | `prompt_builder.dart`、`prompt_template.dart`（含 `{{tasks}}` 与默认模板等价渲染）、`prompt_budget.dart`、`inline_format_tags.dart`（`「」`/`『』`、反相斜体、词内术语保护与嵌套引号还原）、`sentence_splitter.dart`（DP 均衡拆句 + 固定术语隔离）、`translation_postprocessor.dart`（尾字叠字、`#6`/`#16` 对话引号与 `<think>` 剥离）、`post_replace_rules.dart`（无损单遍最长优先替换、多原词 `|` 语法、`SubjectReplacePack` 与排除词保护）、`model_profile.dart`（`Hy-MT3` / 通用指令 / `Sakura` 家族适配与推理标签剥离）、`translation_cache_key.dart`、`translation_debug_log.dart`（内存 50 条环形缓冲）、`translation_options_config.dart`、`model_runtime_config.dart`、`translation_preference.dart`、`worldbook_config.dart`、`translation_style.dart`（通用译风预设）、`translation_result.dart`、`page_text_splitter.dart` |
| `lib/domain/glossary/` | `glossary_term.dart`、`term_type.dart`、`term_matcher.dart`、`punctuation_normalizer.dart`、`glossary_codec.dart`、`glossary_xlsx_codec.dart`（双表 XLSX 编解码） |
| `lib/domain/library/` | `shelf_sort.dart`（4 维排序与 `filterShelfBooksByTitle` 纯书名多词 AND 搜索） |
| `lib/domain/notes/` | `unified_note.dart`（`UnifiedNote` 领域模型） |
| `lib/domain/theme/` | `app_theme_config.dart`（4 套主题预设与单槽自定义色板模型） |

### 2.4 界面层（`lib/features/`）
| 目录 | 核心页面与职责 |
|---|---|
| `lib/features/library/` | `library_page.dart`（2 行紧凑顶栏、纯书名多词 AND 搜索、合集、重置视图、懒挂载 Keep-Alive Tab 动画）、`book_cover_picker_sheet.dart` |
| `lib/features/reader/` | `canvas_reader_page.dart`、`chapter_paginator.dart`、`book_search_drawer.dart`、`paragraph_editor_page.dart`、`selection_action_bar.dart`、`image_preview_page.dart` |
| `lib/features/glossary/` | `glossary_page.dart`（术语库/世界书/译文替换三合一）、`glossary_term_editor_dialog.dart`、`glossary_settings_page.dart`、`worldbook_tab_panel.dart`、`post_replace_tab_panel.dart`、`translation_preferences_tab_panel.dart`（高级模式「自定义附加要求」复用） |
| `lib/features/favorites/` | `word_favorites_page.dart`、`unified_notes_view.dart`、`word_detail_page.dart`、`word_note_page.dart`、`lookup_menu_settings_page.dart` |
| `lib/features/settings/` | `settings_page.dart`（4 分栏：**阅读 / 排版 / 翻译 / 高级**，前 3 栏与书内设置完全同步，底部统一带二次确认「恢复默认」）、`reader_settings_widgets.dart`（含统一 3 级字体与界面字体大小控件、`ReaderTranslationStyleSection`、`SettingsResetFooterButton`）、`typography_controls.dart`、`font_picker_widgets.dart`、`prompt_template_editor_page.dart`、`translation_debug_log_page.dart`、`lookup_token_rules_editor_page.dart`、`custom_theme_editor_page.dart` |
| `android/app/src/main/res/` | 黑白极简非对称扇形叠页「A」应用图标（白底 `#FAFAFA`、光学左移居中、右侧实心竖柱 + 左侧三层扇形描边书页框，`#1A1A1A` / `#616161` / `#A3A3A3`）：遗留 `mipmap-{mdpi..xxxhdpi}/ic_launcher.png` 与自适应 `mipmap-anydpi-v26/ic_launcher.xml` + `ic_launcher_foreground.png` + `values/ic_launcher_background.xml` |
| `lib/features/translation/` | `translation_sheet.dart`（译文块详情与单句重译弹层） |

---

## 三、工具与测试目录（`tool/`、`test/`、`docs/`）

| 目录 | 说明 |
|---|---|
| `tool/run_playground.ps1`、`tool/inference_playground.dart` | 本地推理工作台唯二顶层启动入口（Web UI + CLI 批跑） |
| `tool/playground/` | `playground_core.dart`（与 App 同源引擎/配置/XLSX/输入标注简写转换）、`playground_presets.dart`、`playground_web_ui.dart` |
| `tool/benchmarks/` | `model_smoke.dart`、`run_model_smoke.ps1`、`context_stress_test.dart`、`kv_prefix_bench.dart`、`pref_adherence_bench.dart`、`p33_translation_experiments.dart` |
| `tool/scripts/` | `build_ecdict.py`、`make_fixture.py`、`make_import_fixture.py`、`parse_epub.dart`、`fast_cycle.sh` |
| `tool/playground_local/` | **已 `.gitignore`**；存放用户本地自定义样例与对照结果 JSON |
| `test/reader/` | 阅读器分页、排版、断词、断段、定位与查词单测 |
| `test/translation/` | Prompt 构建、后处理、缓存键与队列单测 |
| `test/glossary/` | 术语匹配、仓库与导入导出单测 |
| `test/data/` | Drift 数据库与基础仓库单测 |
| `test/features/` | 主界面、主题与安全审计测试 |
| `test/regression/` | P2.5–P3.5 及发布版跨模块回归测试 |
| `test/tool/` | 本地推理工作台核心单测 |
| `docs/plans/` | 当前路线图与阶段规划（`roadmap.md`、`p2-plan.md`、`p3-plan.md`、`p3.6c-experiments.md`） |
| `docs/reference/` | 长期技术参考（引擎决策、色板、安全审计、排版分页方案） |
| `docs/releases/` | 版本发布说明（`release-1.0.x.md`） |
| `docs/reports/p0..p3/` | 历史阶段交付报告归档 |
| `docs/screenshots/` | 文档配图 |

新增文件的放置规则以及结构变动后的文档同步义务（必同步更新本文件与 [README.md](../README.md) 目录树），以根目录 [AGENTS.md](../AGENTS.md) 第 2、4 节为强制标准。
