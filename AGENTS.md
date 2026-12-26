# AnchorReader 开发与 Agent 协作规范

本文件是面向后续开发者与 AI Agent 的**根目录速查规范**。动手改代码、建文件或写文档前，请先按本文件自检。

## 1. 文档阅读顺序（单一事实来源）

1. [README.md](README.md) — 项目定位、功能概览、本地运行与发布流程
2. [docs/architecture.md](docs/architecture.md) — 分层架构、模块职责、入口类与纯 Dart 边界
3. [docs/contracts.md](docs/contracts.md) — 数据库 v13、XLSX/CSV 术语库全字段、Prompt 与角括号线格式、缓存指纹、EPUB 修订层、自定义词典与工作台 JSON 契约
4. [docs/plans/roadmap.md](docs/plans/roadmap.md) 与 [docs/plans/p3-plan.md](docs/plans/p3-plan.md) — 当前里程碑与待推进事项

历史交付报告已归档到 `docs/reports/{p0,p1,p2,p3}/`，仅作追溯参考；涉及**当前格式与字段规范**时，一律以 `docs/contracts.md` 和对应源码为准。

## 2. 强制文件放置与分类规则

**严禁**再向 `docs/`、`test/`、`lib/data/services/`、`lib/domain/reader/`、`tool/` 根目录平铺堆放业务文件。新建文件必须按以下规则归入子目录：

| 类别 | 目标目录 | 放置规则与示例 |
|---|---|---|
| 翻译/模型服务 | `lib/data/services/translation/` | 推理引擎、队列、模型管理、基准服务 |
| EPUB/书籍服务 | `lib/data/services/epub/` | 导入、解析、L1/L2 缓存、补丁导出 |
| 词典服务 | `lib/data/services/dictionary/` | SQLite 词典加载/校验、查词 Token 规则存储 |
| 系统/辅助服务 | `lib/data/services/system/` | 字体导入、冷启动主题同步、系统状态、ZIP 备份导出 |
| 阅读器 EPUB 领域 | `lib/domain/reader/epub/` | 文档模型、TOC、章节编辑、修订层、断段修复、链接过滤 |
| 阅读器排版领域 | `lib/domain/reader/typography/` | 字号/字体/间距、首行缩进、断词与可见连字符、图片布局、阅读偏好 |
| 阅读器导航领域 | `lib/domain/reader/navigation/` | 阅读位置、快速跳转、全书搜索、书签与高亮、重映射、滚动进度与防抖 |
| 阅读器交互领域 | `lib/domain/reader/interaction/` | 点按命中、选择范围、查词菜单、Token 规则、非段落查词 |
| 阅读器译文展示领域 | `lib/domain/reader/translation/` | 自动翻译范围、译文块样式、译文富文本渲染、译文重映射、译文字体 |
| 翻译核心领域（纯 Dart 优先） | `lib/domain/translation/` | Prompt 构建、模板、预算、拆句、后处理、`「」`/`『』` 线格式、缓存键、配置模型 |
| 术语核心领域（纯 Dart 优先） | `lib/domain/glossary/` | 术语模型、匹配器、标点归一化、CSV/XLSX 编解码 |
| 页面与 UI | `lib/features/<feature>/` | `library` / `reader` / `glossary` / `favorites` / `settings` / `translation` |
| 领域单元测试 | `test/{reader,translation,glossary,data,features,tool}/` | 按被测模块归类；跨模块阶段回归测试统一放入 `test/regression/` |
| 推理调试工作台 | `tool/playground/` + 顶层入口 `tool/run_playground.ps1`、`tool/inference_playground.dart` | 顶层**仅保留**这两个工作台启动入口，其余逻辑放 `tool/playground/` |
| 基准与实验脚本 | `tool/benchmarks/` | `model_smoke.dart`、`run_model_smoke.ps1`、`*_bench.dart`、`*_experiments.dart` |
| 构建与造样脚本 | `tool/scripts/` | `build_ecdict.py`、`make_*.py`、`parse_epub.dart`、`fast_cycle.sh` |
| 活体文档 | 根目录 `README.md` / `AGENTS.md`，`docs/architecture.md` / `docs/contracts.md` | 随代码演进同步更新 |
| 规划与实验记录 | `docs/plans/` | 路线图、阶段规划、实验报告（如 `p3.6c-experiments.md`） |
| 长期技术参考 | `docs/reference/` | 引擎决策、色板规范、安全审计、排版分页方案 |
| 版本发布说明 | `docs/releases/` | `release-x.y.z.md` |
| 历史阶段交付报告 | `docs/reports/p<N>/` | `p0` / `p1` / `p2` / `p3` 阶段报告，禁止放在 `docs/` 顶层 |
| 截图资源 | `docs/screenshots/` | 静态图片资源，尽量不重复提交大体积二进制 |

新建或移动 `.dart` 文件时，不得留空壳 `export` 转发文件，直接更新全仓库引用并运行 `dart analyze` 与 `flutter test --reporter compact`。

## 3. 核心契约同步自检清单

修改以下任意一项时，**必须同步核查并更新 [docs/contracts.md](docs/contracts.md) 及所有下游消费者**：

- **数据库 Schema**（`lib/core/db/tables.dart`、`app_database.dart`）→ 升级 `schemaVersion`、补迁移并重跑 `build_runner`；
- **术语库 `.xlsx`/`.csv` 字段或表头**（`lib/domain/glossary/glossary_codec.dart`、`glossary_xlsx_codec.dart`）→ 同步检查 App 术语页与 `tool/playground/playground_core.dart`、`playground_web_ui.dart`；
- **Prompt / 采样默认 / 句内格式标记**（`lib/domain/translation/prompt_builder.dart`、`inline_format_tags.dart`、`translation_postprocessor.dart`）→ 同步检查缓存指纹、`tool/playground/` 与 `docs/contracts.md`；
- **纯 Dart 共享约束**：`lib/domain/translation/` 中的配置与核心编解码（如 `ModelRuntimeConfig`、`TranslationOptionsConfig`、`PromptBuilder`、`inline_format_tags.dart`）及 `lib/domain/glossary/` 不得引入 `package:flutter/...`，以便 `tool/inference_playground.dart` 直接复用；
- **EPUB 修订层 / 段落编辑重映射**→ 同步检查 `translation_remap.dart` 与 `annotation_remap.dart`。

## 4. 每轮迭代与文档同步纪律（强制）

### 4.1 触发条件 → 必更新文档矩阵

| 改动类型 | 必更新文档 | 要求 |
|---|---|---|
| **每轮功能开发 / Bug 修复 / 待办推进** | [docs/plans/roadmap.md](docs/plans/roadmap.md)、[docs/plans/p3-plan.md](docs/plans/p3-plan.md) | 同步当前状态、已完成条目与遗留待办；完成完整子阶段里程碑时在 `docs/reports/p<N>/` 新建报告 |
| **项目结构或文档结构改变**（新增/移动/删除文件、目录、脚本、测试分组或文档分类） | [docs/architecture.md](docs/architecture.md)、主 [README.md](README.md) | 更新模块清单与目录树，并在提交前校验文档内相对路径链接无断链 |
| **用户可见功能增删改、依赖/DB 升级或大版本发布** | 主 [README.md](README.md)（发版时另建 `docs/releases/release-x.y.z.md`） | 更新版本状态（区分已发布基线与 `main` 开发进展）、核心功能、常用命令与发布说明 |
| **核心数据格式 / 协议变更**（DB / XLSX / Prompt / 角括号线格式 / 缓存键 / 修订层 / 词典 / 工作台 JSON） | [docs/contracts.md](docs/contracts.md) | 更新契约定义并同步核查全部下游消费者（含 `tool/playground/`） |
| **新增长期工程约定、安全/版权红线或工具链变化** | 本文件（`AGENTS.md`） | 保持精炼、避免重复历史流水 |

> **历史快照冻结规则**：`docs/reports/` 下的历史阶段交付报告只读归档、**禁止回改**；涉及项目当前真实行为时，一律以 4 份活文档 + 现役 `docs/plans/` + 源码为准。

### 4.2 提交前 5 步门禁自检

1. 运行 `dart analyze`（`No issues found!`）与 `flutter test --reporter compact`（全绿）；
2. 按上表「触发条件 → 必更新文档」逐项核对并同步文档（**严禁代码已改但文档滞后**）；
3. 若本轮新增/移动了文件或文档，校验活文档与规划文档内的相对路径链接无断链；
4. 检查 `git status`，确保不含 `samples/`、`tool/playground_local/`、`.gguf`、keystore 或 `build/` 产物；
5. 单轮闭环即做本地 `git commit`（严禁连续多轮堆积未提交改动）。

## 5. 安全、版权与工作流硬约束

- **版权红线**：`samples/` 与 `tool/playground_local/` 均已写入 `.gitignore`。**严禁** `git add samples/` 或 `git add tool/playground_local/`，**严禁**将版权书籍的大段原文粘贴进代码、测试、文档或联网请求。
- **文档通用化约束**：项目活文档、规划文档、契约文档与参考文档必须面向**通用英文小说阅读与翻译**定位，禁止写入特定书籍的书名、角色/设定、专属术语或原文片段；书籍相关信息与原文仅允许出现在本地测试样例（`samples/`、`tool/playground_local/`）或纯合成单元测试中。
- **Git 提交**：默认仅做**本地提交**，未经用户明确要求不得 `git push`。
- **APK 构建**：仅在用户明确要求安装/构建时执行 `flutter build apk` 或 `adb install`。
- **Windows 工具链路径**：
  - Dart：`D:\dev\flutter\bin\dart.bat`
  - Flutter：`D:\dev\flutter\bin\flutter.bat`
  - JDK 21：`D:\Java\JDK21`（构建 APK 前需设置 `JAVA_HOME`）
  - Android SDK / ADB：`D:\Android\Sdk\platform-tools\adb.exe`
- **最小验证命令**：
  ```powershell
  D:\dev\flutter\bin\dart.bat analyze
  D:\dev\flutter\bin\flutter.bat test --reporter compact
  ```
- **本地推理工作台**：
  ```powershell
  .\tool\run_playground.ps1
  ```
