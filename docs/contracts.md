# AnchorReader 核心数据契约与协议规范

本文档是全项目**数据格式、字段含义与跨模块协议的单一事实来源**。修改相关代码前必须对照核查；若有变更，须同步更新本文件与所有消费者（含 `tool/playground/`）。

---

## 一、Drift SQLite 数据库（`schemaVersion = 13`）

源码：[lib/core/db/tables.dart](../lib/core/db/tables.dart)、[lib/core/db/app_database.dart](../lib/core/db/app_database.dart)。  
当前共 **14 张表**：

| 表名 | 主键 | 关键字段与约束 |
|---|---|---|
| `Collections` | `id` | 合集名、创建/更新时间 |
| `Books` | `id` | `fileSha256` 唯一索引、`title`、`author`、`filePath`、`coverPath`、`collectionId`（`SET NULL`） |
| `ReadingProgress` | `bookId` | `cfi`、`cfiEnd`、`progress`、`chapterTitle`（级联删除） |
| `AppSettings` | `key` | 键值配置表（如 `reader.ui_font_scale`、`reader.default_highlight_color`、`reader.translation_debug_button`、运行参数 JSON 等） |
| `GlossaryTerms` | `id` | `bookId`/`collectionId`（级联）、`source`、`target`、`type`、`mode`（`fixed`/`guidance`）、`groupName`、`note`、`priority`、`active`、`caseSensitive`、`attributes`（JSON 对象）、`sourceAliases`（JSON 数组） |
| `TermVariants` | `id` | `termId`（级联）、`wrongText`、`hitCount`、`lastHitAt` |
| `Translations` | `id` | `bookId`（级联）、`sourceHash`、`sourceText`、`targetText`、`sentenceTargets`（JSON）、`glossaryFingerprint`、`promptVersion`、`modelId`、`status`、`userEdited` |
| `CustomTermTypes` | `key` | 按书隔离 `bookId`（可空，级联）、`label` |
| `TermAttributeDefs` | `id` | 按书/合集隔离的自定义属性定义与 `defaultValue` |
| `TermOptionValues` | `id` | 历史属性取值频次记录 |
| `WordFavorites` | `id` (自增) | `word` 唯一索引（区分大小写）、`phonetic`、`translation`、`bookId` |
| `UnifiedNotes` | `id` | 统一笔记（术语/查词/高亮关联）、`kind`、`targetKey`、`targetText`、`bookId`、`content` |
| `ReaderHighlights` | `id` | `bookId`（级联）、`chapter`、`startBlock`、`startOffset`、`endBlock`、`endOffset`、`selectedText`、`note`、`color`、`chapterTitle`、`noteId` |
| `Bookmarks` | `id` | `bookId`（级联）、`chapter`、`block`、`offset`、`chapterTitle`、`excerpt`、`progress` |

> **v13 变更记录**：已移除书籍标签功能，按外键顺序删除 `book_tag_links` 与 `book_tags`。

---

## 二、术语库 `.xlsx` / `.csv` 三合一导入导出契约

源码：[lib/domain/glossary/glossary_codec.dart](../lib/domain/glossary/glossary_codec.dart)、[lib/domain/glossary/glossary_xlsx_codec.dart](../lib/domain/glossary/glossary_xlsx_codec.dart)。  
**App 与本地推理工作台（`tool/playground/playground_core.dart`）共用同一个 `parseGlossaryXlsx` 解析器。**

### 2.1 Sheet 1：`术语表`
- **前导配置行（可选）**：以 `#SETTING` 开头，支持 `defaults`、`types`、`options`（CSV 中还支持 `worldbook`、`preference`）。
- **11 个固定列**（导出为中文表头，导入兼容中英文别名）：

| 序号 | 中文表头 | 英文/别名 | 值格式与默认 |
|---:|---|---|---|
| 1 | `原文` | `source` / `word` / `源词` / `英文源词` | 必填，非空 |
| 2 | `译名` | `target` / `translation` / `目标译名` | 必填；`guidance` 模式下为建议文本 |
| 3 | `类型` | `type` / `typeKey` / `typeLabel` | 内置：`角色名`/`地名`/`组织`/`专名`，或自定义类型 |
| 4 | `英文别名` | `sourceAliases` / `aliases` / `译名变体` / `别名` | `\|` 分隔列表（导入亦接受全角 `｜`、逗号、分号） |
| 5 | `区分大小写` | `caseSensitive` / `强制匹配大小写` / `大小写` | `是`/`否` 或 `true`/`false` |
| 6 | `错误变体` | `variants` / `变体` | `\|` 分隔列表，供后处理自动修复错译 |
| 7 | `备注` | `note` / `笔记` | 可选字符串 |
| 8 | `是否启用` | `active` / `enabled` / `启用` | `是`/`否` 或 `true`/`false` |
| 9 | `适用范围` | `scope` / `范围` | `本书`/`book` 或 `本合集`/`collection` |
| 10 | `分组` | `group` / `groupName` / `group_name` | 仅展示分组，**不注入**翻译 Prompt |
| 11 | `条目模式` | `mode` / `模式` / `词条模式` | `固定译名`/`fixed` 或 `译法建议`/`guidance` |

- **末尾动态属性列**：从第 12 列起按 `属性1名称` / `属性1值`、`属性2名称` / `属性2值`… 成对存放，写入 `GlossaryTerm.attributes`。

### 2.2 Sheet 2：`世界书与译文替换`（兼容读取旧版 `世界书与翻译偏好`）
表头：`类别` | `范围` | `是否启用` | `内容`
- `类别` 为 `世界书`（`worldbook`）：`范围` 支持 `本合集`/`本书`，并记录 `enabledForBook`（停用时工作台不强制覆盖当前世界书）。
- `类别` 为 `译文替换`（`post_replace`）：`范围` 支持 `本合集`/`本书`，`内容` 为 `原词 => 替换词`（原词支持 `|` 合并多词；导入同时兼容第 5 列独立替换词及 `->`/`→` 分隔符）。
- `类别` 为 `主体替换包`（`subject_replace_pack`）：`范围` 支持 `本合集`/`本书`，`内容` 为 `主体词|量词|禁用子项(逗号分隔)`（CSV 中为 `#SETTING,subject_replace_pack,<scope>,<enabled>,<payload>`）。
- `类别` 为 `替换排除词`（`post_replace_exclude`）：`范围` 支持 `本合集`/`本书`，`内容` 为 `|` 分隔的英文/源文排除词。
- `类别` 为 `翻译偏好`（`preference`）：向后兼容读取旧版导出的偏好条目；CSV 中通过 `#SETTING,post_replace,...` 与 `#SETTING,post_replace_exclude,...` 同步支持。

---

## 三、翻译 Prompt、单 token 格式标记与缓存契约

源码：[prompt_builder.dart](../lib/domain/translation/prompt_builder.dart)、[inline_format_tags.dart](../lib/domain/translation/inline_format_tags.dart)、[translation_postprocessor.dart](../lib/domain/translation/translation_postprocessor.dart)、[translation_options_config.dart](../lib/domain/translation/translation_options_config.dart)。

### 3.1 默认 Prompt 拼装顺序（`promptVersion = 'p0.2-v5'`）
无默认 system prompt，全部作为单条 user message 发送：
1. `【背景信息】`（世界书 ≤ `1000` 字符，固定放最顶部以复用 KV Prefix Cache）
2. `前文参考：`（滑动上下文已统一为**仅原文** `sourceOnly` / 关闭 `off`；`source_and_target` 旧配置自动迁移为 `sourceOnly`；**按字符预算从近到远整句截断** `slidingContextMaxChars`，默认 **`300`**、范围 **`100–800`**、步长 `50`，旧配置无该字段时按 `(slidingContextSentences * 150).clamp(100, 800)` 自动迁移；单句超预算但在 **`1.35×`** 弹性上限内时保留整句，超过则按空白词边界保留尾部 `maxChars` 字符；严格先经 `SentenceSplitter.splitFineSentences` 切为独立句，确保合并长块不放大注入）
3. `参考下面的翻译：`（`fixed` 固定术语）
4. `参考译法（按语境灵活选择）：`（`guidance` 建议条目，`PromptBuilder.guidanceHeader`）
5. `【待翻译文本】`
6. `【翻译任务】`（`{{tasks}}` 占位符统一生成带序号官方结构；`defaultPromptTemplate` 与留空内置路径 **100% 等价**；自定义模板同时省略 `{{tasks}}` 与 `{{style}}` 时自动追加 `tagClause` 保护格式指令）

### 3.2 默认采样参数与选项迁移（`Hy-MT3-1.8B-Q8_0.gguf`）
- `temp = 0.0`（可调 `0.0–1.0`，高级模式展示分段警示）、`topP = 0.6`、`topK = 20`、`penalty = 1.05`、`stopSequences = ['<｜hy_place▁holder▁no▁2｜>']`。
- `TranslationOptionsConfig` 当前写入 `schemaVersion = 2`：`injectTermAttributes` 与 `injectTermNotes` 默认均为 `false`，读取无 `schemaVersion` 的旧版 v1 JSON 时自动迁移为 `false`。
- `TranslationStyle` 提供 4 档通用 1.8B 安全译风预设：`通用小说`（`literary`，默认空指令）/ `轻快口语`（`colloquial`）/ `严肃文学`（`formal`）/ `贴近原文`（`literal`），不含全局代词覆盖规则。

### 3.3 句内格式标记协议（`inlineTagWireVersion = 'corner_v2'`）
- **模型传输层（wire format）**：斜体 **`「…」`**、粗体 **`『…』`**（各 1 token/符号，实测保留率 4/4，采用最小严格嵌套发射 `『「…」』`，避免冗余闭合重开）。
- **规范存储与渲染层（canonical format）**：校验通过后统一归一化为 `<i>…</i>` / `<b>…</b>`，保持 SQLite 缓存与富文本渲染 100% 兼容。
- **碰撞保护**：原文若已含 `「`/`」` 则跳过斜体注入，若已含 `『`/`』` 则跳过粗体注入。
- **词内斜体术语保护（`#18`）**：当匹配术语库词条内仅部分字符带斜体/粗体时，不向词内插入 `「」`/`『』`（保持完整复合词命中术语库）；PC 工作台同步使用 `stripIntraWordWireMarkersForMatchedTerms`。
- **嵌套角括号还原（`#8`）**：当原文含双引号且输出出现平衡两层 `「…「…」…」` 时，外层还原为中文对话引号 `“…”`，内层保留解码为 `<i>…</i>`。
- **尾字叠字与对话引号护栏（`#21` / `#6` / `#16`）**：`TranslationPostprocessor` 对 `<(i|b)>([^<>]+?)(了|着|过)</\1>\3` 去重；当译文完全不含任何引号/角括号时，对整句被单对引号包裹的句式补回外层 `“…”`，对「句首完整引号句 + 空白 + 大写非引语叙述」且译文含 ≥2 句的句式给首句补回 `“…”`（逗号归属语如 `“Hi,” he said.` 严格跳过）。
- **动态多格式反相与复合耦合**：独立检测斜体与粗体两个通道——整句全斜体/全粗体时置 `wholeSliceItalic`/`wholeSliceBold` 且省略对应标记；反相后标记对数更少（或两段间无句界分隔且长度比 ≥ 2x）时置 `invertItalic`/`invertBold`，改用更少标记包裹未样式化词；若双通道最终有效标记区间完全重合，置 `coupledBoldToItalic = true` 仅发射单对 `「…」` 送模，后处理按通道分别还原为 `<b><i>…</i></b>` / `<i>…</i><b>…</b>` 等复合 HTML；模型丢失/损坏标记时保守回退包裹对应通道。分句器基于 `styleSpans` 动态检测每句格式极性（`normal`/`allStyled`/`inverted`），禁止普通句与反相句在同一通道强行混并。
- **单句防回刷**：`buildTranslationRichLayout` 在单句存在显式 `<i>` 或 `<b>` 区间时，禁止启发式子句规则将对应通道重新覆盖到未标记词上。

### 3.4 译文后处理替换（无损即时生效）
源码：[post_replace_rules.dart](../lib/domain/translation/post_replace_rules.dart)、[post_replace_repository.dart](../lib/data/repositories/post_replace_repository.dart)。
- **持久化**：按 `post_replace.collection.<id>` / `post_replace.book.<id>` 存于 `AppSettings`（零 DB 迁移）。
- **语法与折叠包**：普通规则支持多原词 `|` 合并语法（如 `其他人|别人 => 其他同伴`）；支持折叠式 **`SubjectReplacePack`**（配置 `noun` + `classifier` 与 `disabledKeys`，展开为 `others` / `you_each` / `each` / `nobody` / `everyone` / `people`［默认停用］）。
- **语义与优先级**：不改写原始 `Translations` 缓存、不进入翻译缓存键；阅读显示与长按复制前统一调用 `applyPostReplaceRules`，展开优先级为 `合集主体包 → 本书主体包 → 合集显式规则 → 本书显式规则`（显式规则覆盖主体包）。
- **安全护栏**：单遍最长 `from` 优先交替正则（不级联二次替换）、仅作用于 `<i>`/`<b>` 标签之外纯文本、整句英文排除词（ASCII 按 `\b` 单词边界大小写不敏感匹配）命中时跳过整句替换。

### 3.5 多 GGUF 本地模型管理与 `ModelProfile` 家族适配
源码：[model_profile.dart](../lib/domain/translation/model_profile.dart)、[model_manager.dart](../lib/data/services/translation/model_manager.dart)、[llama_translation_engine.dart](../lib/data/services/translation/llama_translation_engine.dart)。
- **本地多模型**：`ModelManager.importModel()` 保留真实文件名（消毒后确保 `.gguf` 后缀，体积校验下限 `200 MiB`）写入 `models/` 目录并自动切换；`listModels()` / `selectModel()` / `deleteModel()` 支持多模型切换与按 `modelId` 自动隔离译文缓存。
- **家族适配（`ModelFamily`）**：自动识别（可于高级模式按模型手动覆盖存入 `TranslationOptionsConfig.modelFamilyOverrides`）：
  - `hy_mt`：单 `user` 消息、无 `system`、`temp=0.0`、`topP=0.6`、`topK=20`、`penalty=1.05`、Hy-MT3 专属停止符；
  - `general_chat`（Qwen/Gemma/Llama 等）：标准 `system` + `user`、`temp=0.1`、`topP=0.85`、`topK=40`、`penalty=1.05`、空停止符（依赖 GGUF 模板）、自动剥离 `<think>...</think>`；
  - `sakura`：Sakura 专用 `system` + `user` 与 `<think>` 剥离。
- **上下文窗口**：`ModelRuntimeConfig.contextChoices` 扩展至 `[1024, 2048, 3072, 4096, 8192]`。

### 3.6 译文排版非缓存配置、界面字体缩放与分栏重置契约
- **非缓存显示选项**：`TranslationTypographyConfig.serifUprightBold`（默认 `true` = 字重 `600`，`false` = `400`，仅在「字体区别」+ 衬线译文字体时生效）、`sentenceInterleaveDisplay`、`retranslateSingleSentence`、`temperature` 均**不进入**翻译缓存键。
- **界面字体缩放（`reader.ui_font_scale`）**：范围 `0.85–1.25`（步长 `0.05`，默认 `1.00`），通过 `MaterialApp.builder` 全局 `TextScaler.linear(uiFontScale)` 生效；阅读器滚动与翻页正文化布强制隔离为 `TextScaler.noScaling`，避免影响书籍排版与分页几何。
- **分栏「恢复默认」资产保护契约**：`BookRepository.resetReadingSettings()` / `resetTypographySettings()` / `resetTranslationSettings()` 仅原子重置所属页签的全部字段——保留已导入字体列表（`customFonts`）、自定义主题配色（`customTheme`）、本地 GGUF 模型、术语库、世界书、自定义 Prompt 模板（`customPromptTemplate` / `modelPromptTemplates` / `modelFamilyOverrides`）及译文缓存；跨页签字段（如「阅读」中的字体选择与「排版」中的 `sentenceInterleaveDisplay` / `retranslateSingleSentence` / `preserveInlineFormatTags`）互不覆盖。
- **缓存键组成**：`TranslationCacheKey` 综合 `bookId`、`sourceHash`、`glossaryFingerprint`、`promptVersion`、`modelId`、`styleId`。  
  `blockFingerprintRaw` 包含 `split`、`merge`、`splitAlgo: 'dp_v2'`、`safeTerms`（启用分句时）、`tags`、`worldbook`、`preferences`、`template`、`ctxEnabled`、`ctxMode`、`ctxMaxChars`、`ctxSeed`、`invertItalicMask` / `invertBoldMask` / `coupledBoldToItalicMask`（若有）、各句 `prompt.fingerprint`（含 `inlineTagWire: 'corner_v2'` 当句含标记时）。

### 3.7 统一单阶段 DP 拆句与安全术语上限（`dp_v2`）
源码：[sentence_splitter.dart](../lib/domain/translation/sentence_splitter.dart)、[term_matcher.dart](../lib/domain/glossary/term_matcher.dart)。
- **去重安全术语上限**：按去重 `termId` 计，仅统计启用中的 `fixed` 固定术语（`guidance` 译法建议不计入阻断）；默认安全上限 `defaultSafeTermsPerChunk = 6`（实际取 `min(6, maxTermsPerSentence)`）。
- **弹性目标字长**：保留 `balanced`（目标 `180` / 上限 `320`）与 `longChunk`（目标 `280` / 上限 `360`）；`targetMergeChars` 作为理想目标而非硬切点，允许为保护代词句或吸收短尾在 `maxSentenceChars` 内弹性超目标合并。
- **中文有歧义代词分层惩罚**：全句扫描**翻译时存在中文歧义**的代词（`they`/`them`/`their`/`theirs`/`themselves`/`it`/`its`/`itself`/`this`/`that`/`these`/`those`/`other`/`others`/`another`/`each`/`both`/`either`/`neither`/`one`/`ones` 及句首 `the other/others/one/ones`）；句首高惩罚（`12000`）、句中中惩罚（`4500`）、无歧义句 `0`。**排除**中文无歧义的 `he`/`him`/`his`/`himself`/`she`/`her`/`hers`/`herself` 及第一/二人称代词。
- **格式极性隔离**：仍禁止同一通道的 `inverted` 反相句与 `normal` 普通句混并（`inverted + allStyled` 允许合并）。

---

## 四、EPUB 修订层、文档缓存、滚动让步与笔记重映射

源码：[book_edit_overlay.dart](../lib/domain/reader/epub/book_edit_overlay.dart)、[epub_document_cache.dart](../lib/data/services/epub/epub_document_cache.dart)、[toc_helper.dart](../lib/domain/reader/epub/toc_helper.dart)、[translation_remap.dart](../lib/domain/reader/translation/translation_remap.dart)、[annotation_remap.dart](../lib/domain/reader/navigation/annotation_remap.dart)、[translation_service.dart](../lib/data/services/translation/translation_service.dart)。

- **EPUB 文档缓存**：`EpubDocumentCache.cacheVersion = 3`（含异常空白清洗与内联样式合并）。
- **修订层与重映射**：手动合并/拆分/编辑段落保存在 `BookEditOverlay` 修订层（不破坏原始 EPUB），保存时同步重映射译文缓存、`ReaderHighlights` 与 `Bookmarks` 的 `(chapter, block, offset)`。
- **章节与锚点**：章节展示与排序统一基于 `doc.toc` 动态解析逻辑章节标题；高亮/书签跳转支持基于 `selectedText` / `excerpt` 的文本锚点兜底定位。
- **翻译滚动让步**：`TranslationService.setUiScrolling` 在 UI 滚动时对自动翻译任务（`!manual`）最多让步 `600ms`；`setAutoTranslationPaused` 在抽屉/设置弹层打开时暂停自动预译。

---

## 五、自定义词典 `.db` 与全量 ZIP 备份

源码：[dictionary_service.dart](../lib/data/services/dictionary/dictionary_service.dart)、[app_data_export_service.dart](../lib/data/services/system/app_data_export_service.dart)。

- 自定义词典独立存放在 `ApplicationSupport/user_dict/`，与内置解压目录 `dict/` 隔离。
- 导入时在后台 Isolate 执行 `PRAGMA quick_check` 与 `entries` 必要列校验，失败不覆盖现有词典；支持一键恢复内置词典。
- 全量 ZIP 导出排除全部 5 个可重建/大体积顶层目录：`models`、`epub_doc_cache`、`exports`、`dict`、`user_dict`（以及任意 `.gguf`、`.gguf.part`、`.gguf.tmp` 文件）。

---

## 六、本地推理工作台 JSON 互通规范

源码：[tool/playground/playground_core.dart](../tool/playground/playground_core.dart)、[tool/inference_playground.dart](../tool/inference_playground.dart)。

- **导入 App 调试 JSON**：直接粘贴 App「翻译调试 → 复制 JSON」输出（`TranslationDebugRecord`），自动还原 `sourceText`、`taggedSourceText`、`promptUser`、`contextEntries`、`styleId` 与采样参数。
- **导出 App 兼容配置 JSON**：`schema: 'anchor_reader_playground_export_v1'`，含 `modelRuntimeConfig`、`translationOptionsConfig`、`sampling`、`customPromptTemplate`、`worldbook`、`preferences`、`glossary`；会话与 `.xlsx` 导入同时同步 `postReplace` 无损替换规则与排除词，预览与运行链路对齐 App `#18` / `#8` / `#6` / `#21` 护栏。
- **保存评估对比结果 JSON**：`type: 'playground_eval_results_v2'`，保存于 `.gitignore` 排除的 `tool/playground_local/`；**不转储完整术语库与完整 Prompt**，仅保留紧凑 `summary`（含 `glossaryCount`、模型/采样/风格/世界书/偏好/模板）与每轮 `items`（`context`、`source`、`wireSource`［若不同］、`matchedFixedTerms`/`matchedGuidanceTerms`、`output`、`rawOutput`［若不同］、`expected`、`reviewNote`、`warnings`/`repairs`、`baselineOutput`、`metrics`）。加载接口同时兼容 `v1`、`v2` 与完整会话配置 JSON。
- **输入标注简写转换（`InputMarkupConfig`）**：默认开启 `*...*` → `「...」`、`**...**` → `『...』`、`***...***` → `『「...」』`，并兼容直接粘贴 `<i>...</i>`/`<b>...</b>`；送模前自动执行 `foldInvertedFormatWireMarkers` 反相折叠与复合耦合（多词空格术语不误伤整词正斜体对比）。
- **拆句模拟与后文前瞻实验（`PlaygroundSplitConfig` / `PlaygroundLookaheadConfig`）**：工作台右半区拆分为 **「翻译测试」 / 「拆句测试」** 双标签页（独立维护 `cases` 与 `splitCases`）。支持 `splitConfig`（`off` / `app_current`［安全上限6+目标180］ / `term_capped`［自定义上限+字长，兼容旧别名 `single_fixed`］ / `no_isolation`［无术语上限］ / `fine` / `long_chunk`、`targetMergeChars`、`maxSentenceChars`、`minFragmentChars`、`maxTermsPerChunk`）、`lookaheadConfig`（`off` / `fallback_when_no_prev` / `always`、`header`、`maxChars`）及每条样例可选 `nextContext`；新增 `POST /api/split_preview`（无模型多策略对比）与 `POST /api/import_notes_text`（批量导入阅读笔记纯文本）。

---

## 七、阅读笔记纯文本导入导出契约

源码：[reading_notes_codec.dart](../lib/domain/reader/navigation/reading_notes_codec.dart)、[annotation_remap.dart](../lib/domain/reader/navigation/annotation_remap.dart)、[reader_annotations.dart](../lib/domain/reader/navigation/reader_annotations.dart)。

- **导出格式**（4 行一段，段间空行；一键复制到剪贴板，空笔记固定输出 `笔记：“”`）：
  ```text
  2026-12-25 18:30:15
  琥珀黄
  原文：“<selectedText>”
  笔记：“<note>”
  ```
- **导入容错**：兼容仅日期（`YYYY-MM-DD` / `YYYY/MM/DD`）、省略/未知颜色（回退默认高亮色）、省略或任意前缀标签（仅提取成对弯/直引号内文本）、句内嵌套弯/直引号、多行跨段引号（含引号内空行与未闭合对话）及单引号纯高亮。
- **定位、去重与未定位**：精确全书查找优先，未命中再做单段归一化查找及 `\n` 跨段连续块匹配；唯一命中自动定位；`2–5` 处命中弹出候选选择器（展示章节与高亮上下文片段，默认「保持未定位」）；**超过 5 处或截断的多处匹配直接标为未定位**（不再静默取首处）；跳过同书「同原文 + 同笔记」重复项；未定位记录保存为 `chapter = -1, startBlock = -1`（`TextHighlight.isUnlocated`）并在界面标注 `未定位`、弹窗精简区分「未匹配 / 多处匹配」数量，点击可自动填入全书搜索。
- **批量管理**：阅读笔记列表支持长按进入多选模式，提供全选/取消全选、导出所选、批量修改颜色与批量删除（单事务操作）。

### 7.1 术语库别名/错误变体通配符
- 源码：[glossary_term.dart](../lib/domain/glossary/glossary_term.dart)（`glossaryWildcardSymbol = '^'`）。
- `sourceAliases`（原词别名）与 `variants`（错误变体）统一使用 **`^`** 指代该词条的原词或目标译名（支持 `^`、`^s`、`^ed`、`^'s`、`re^`、`re^ing`、`^们`、`老^`）；不含 `^` 的连字符（如 `-s`、`two-leg`、`self-`）严格保留为字面量，规避英文连字符与 Excel 公式符冲突。
