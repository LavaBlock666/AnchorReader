# AnchorReader

离线优先的英文小说阅读器。目标是把英文小说中的专名、种族名和世界设定稳定地带进中文译文，而不是把整本书交给会反复改名的通用机翻。

**当前版本：已发布 `v1.1.0+5`（[release-1.1.0.md](docs/releases/release-1.1.0.md)）；完成 P3.1–P3.7 与 P3 收尾全部内容（含字符预算整句截断滑动上下文、无损译文替换「主体称谓替换包」+ 多原词 `|` 合并、本地多 GGUF 模型切换与纯 Dart `ModelProfile` 家族自动适配、黑白极简扇形叠页「A」自适应图标，DB `schemaVersion = 13`）**

## 必读文档导航

- **[AGENTS.md](AGENTS.md)** — 开发者与 Agent 协作规范、**强制文件放置规则**与核心自检清单
- **[docs/architecture.md](docs/architecture.md)** — 完整分层架构、每个模块职责与用法说明
- **[docs/contracts.md](docs/contracts.md)** — DB v13 表结构、XLSX/CSV 术语库全 12 列、Prompt 与 `「」`/`『』` 单 token 标记、反相斜体、缓存指纹与工作台 JSON 契约
- **[docs/plans/roadmap.md](docs/plans/roadmap.md)** / **[docs/plans/p3-plan.md](docs/plans/p3-plan.md)** — 里程碑路线图与 P3.6 待办规划
- **[docs/plans/p3.6c-experiments.md](docs/plans/p3.6c-experiments.md)** — 本地 `Hy-MT3-1.8B-Q8_0` 合成对照实验与工作台使用说明

## 技术栈

- Flutter 3.50.1 / Dart 3.14
- 阅读器：自绘 CanvasReader（EPUB Isolate 解析与 L1/L2 文档缓存，行级分页引擎 v2 + `ScrollablePositionedList` 滚动，全局 `SmoothScrollPhysics` 防抖）
- 本地推理：`llamadart`（`llama.cpp` CPU / 实验性 Vulkan GPU 回退；支持本地多 `.gguf` 导入切换与 `ModelProfile` 家族自动适配：`Hy-MT3` / 通用指令模型 `Qwen·Gemma·Llama` / `Sakura`，支持 KV Prefix Cache、Q8_0 KV 量化、FlashAttention、`ctx` 最高 `8192` 与 `<think>` 剥离）
- 数据库：Drift + SQLite，`schemaVersion = 13`（14 张表）
- 状态：Riverpod
- 词典：内置 ECDICT 迷你库（57,829 词条），支持自定义 `.db` 词典导入（`ApplicationSupport/user_dict/`）与一键恢复内置
- 字体：内置 6 款开源字体 + 本地 `.ttf`/`.otf`/`.ttc` 手动导入

## 核心功能

- **书架**：2 行紧凑顶栏、EPUB 导入与 SHA-256 去重、封面自定义、合集分组、**纯书名多词 AND 搜索**、4 维排序持久化与「重置视图」（已移除与合集重复的标签功能）
- **阅读与笔记**：竖屏锁定（支持 `resizeableActivity` 分屏/小窗自适应边距与防抖重排）、分页/滚动切换（全应用统一防抖滚动）、逻辑章节标题动态解析、查找定位避开顶部查找框且自动选最近匹配、长按选择手柄近边缘自动左右翻转对齐、查词窗与生词详情词性标注主题色高亮、高亮复制/默认色/按色筛选/纯高亮空笔记保存/编辑页内改色/**长按多选批量管理（导出所选/批量改色/批量删除）**、打开阅读笔记自动定位至上次点击或距当前位置最近的笔记、**阅读笔记纯文本剪贴板导出与导入（支持多行与嵌套引号、跨段匹配、多处匹配 2–5 处弹窗选择/>5 处未定位、去重、未定位徽章与精简提醒弹窗）**、手动段落编辑与高亮/书签同步重映射、启发式断段修复、连词符行首孤立防护
- **主题与译文排版**：4 套预设 + 单槽自定义主题；界面/正文/译文三级字体继承、中文译文「字体区别」与「加粗衬线译文正体」开关（`600` vs `400`）
- **翻译引擎**：**统一单阶段 DP 拆句（`dp_v2`）**（去重安全固定术语上限 `6` 条/块、贴近目标块大小弹性合并、仅中文有歧义代词 `it`/`they`/`them` 等分层合并保护，设置「翻译」提供 3 档段落合并策略切换）、滑动上下文统一为**仅原文**（**按字符预算从近到远整句截断** `slidingContextMaxChars`，高级模式可调 `100–800` 字符、步长 `50`、默认 `300`，单句 `1.35×` 弹性容忍，超长句按词边界保留尾部）、世界书（1000 字）+ **译风预设**（通用小说 / 轻快口语 / 严肃文学 / 贴近原文）+ 等价修复版按模型 Prompt 模板（含 `{{tasks}}` 与格式标记兜底）、**单 token 角括号 `「」`/`『』` 格式标记、动态多格式（斜体/粗体/复合）反相折叠与耦合**、词内斜体术语保护（`#18`）、嵌套角括号对话引号还原（`#8`）、整句外层引号补全（`#6`）、斜体尾字叠字护栏（`#21`）、**无损译文后处理替换规则**（显示与复制即时生效、不改缓存）、50 条内存翻译调试缓冲（块级调试按钮由「高级 → 翻译调试」开关控制，按时间降序，直达 Prompt 模板编辑）
- **术语、世界书与译文替换三合一页**：`固定译名` / `译法建议` 双模式、11 固定列 + 动态属性双表 XLSX / CSV 导入导出（Sheet 2 `世界书与译文替换`，兼容旧版偏好行）、英文别名与错误变体（支持 `^` 通配符指代原词/译名）、分组与范围隔离；无损后处理替换支持**折叠式「主体称谓替换包」**、多原词 `|` 合并语法、最长原词单遍替换与整句英文排除词保护
- **设置 4 分栏（渐进式分层，书内前 3 栏 100% 同步）**：**阅读 / 排版 / 翻译 / 高级**（「阅读 → 显示」将 3 级字体下拉框与统一导入/管理本地字体按钮紧邻排列，其后为 **`界面字体大小`（`85%–125%`）**/ 字号 / 字重 3 滑杆；`亮度跟随系统` 开关置于亮度滑杆上方；`屏蔽过短文内链接` 仅高级模式可见；正文化布隔离字体缩放；「排版」合并单一译文预览框、`译文术语高亮` 上移、移除原 `智能修复断段` 开关并仅保留段落编辑页内入口、高级模式控制「译文斜体样式以字体区别」与「加粗衬线译文正体」；「翻译」首模块命名为「通用」，恢复 3 档段落合并策略并同步 `Context Size`，已移除过时「注入预算」卡片；前 3 栏底部均提供带二次确认、保留用户资产的「恢复默认」）

## 目录结构

```
lib/
├── app/                     应用入口、主题、Riverpod Providers
├── core/{db,widgets}/       Drift 数据库 (v13) 与通用组件
├── data/
│   ├── models/              数据辅助模型
│   ├── repositories/        9 个 Drift 仓库
│   └── services/            translation / epub / dictionary / system
├── domain/
│   ├── reader/              epub / typography / navigation / interaction / translation
│   ├── translation/         纯 Dart 翻译核心（Prompt、标记、拆句、后处理、配置）
│   ├── glossary/            纯 Dart 术语核心（匹配、CSV/XLSX 双表编解码）
│   └── {library,notes,theme}/
└── features/                library / reader / glossary / favorites / settings / translation
test/                        reader / translation / glossary / data / features / regression / tool
tool/
├── run_playground.ps1       本地推理调试工作台启动入口（Windows）
├── inference_playground.dart 工作台 Web 服务与 CLI 批跑入口
├── playground/              工作台核心（复用 App 纯 Dart 源码、XLSX 全字段、输入标注简写）
├── benchmarks/              模型冒烟与基准脚本
└── scripts/                 词典构建、造样与快速构建脚本
docs/
├── architecture.md          模块地图与职责用法
├── contracts.md             核心数据契约与协议规范
├── plans/                   路线图、阶段规划与实验报告
├── reference/               长期技术参考
├── releases/                发版说明
├── reports/{p0,p1,p2,p3}/   历史阶段报告归档
└── screenshots/             文档配图
```

## 本地运行与常用命令

```powershell
# Flutter 在 D:\dev\flutter，Android SDK 在 D:\Android\Sdk
$env:JAVA_HOME = "D:\Java\JDK21"
$env:ANDROID_HOME = "D:\Android\Sdk"

D:\dev\flutter\bin\flutter.bat pub get
D:\dev\flutter\bin\dart.bat run build_runner build
D:\dev\flutter\bin\dart.bat analyze
D:\dev\flutter\bin\flutter.bat test --reporter compact
```

启动**本地推理调试工作台**（支持手动改参数/提示词/样例、导入同格式 XLSX 术语库、自定义输入标注自动转 `「」`/`『』`、预期译文对照与保存分析结果）：

```powershell
.\tool\run_playground.ps1
```

增量构建 Android Release APK（仅需要真机测试时运行）：

```powershell
D:\dev\flutter\bin\flutter.bat build apk --release --target-platform android-arm64 --no-pub
```

一键构建→安装→启动：

```bash
tool/scripts/fast_cycle.sh debug <serial>
```

## 模型与词典

- **模型**（不入 APK）：`Hy-MT3-1.8B-Q8_0.gguf`，查找顺序：设置页导入路径 → `Android/data/com.anchorreader.app/files/models/` → 应用内部 `files/models/` → `/data/local/tmp/`。
- **词典**：内置 `assets/dict/ecdict_mini.db`，构建脚本 `tool/scripts/build_ecdict.py`（依赖未入库的 `dict/ecdict.csv`）；运行期支持在设置页导入兼容结构的自定义 `.db` 词典。

## Release 签名与发布到 GitHub Releases

- **签名配置**：`android/anchor-release.jks` 与 `android/key.properties` 均已 gitignore（含密钥，请自行备份），`build.gradle.kts` 从 `key.properties` 读取 release 签名。换正式签名后不能覆盖安装 Debug 签名版本，需先卸载重装。
- **发布步骤**：
  1. 更新 `pubspec.yaml` 的 version / build number，并新建 `docs/releases/release-x.y.z.md`；
  2. 执行 `dart analyze` 与全量 `flutter test --reporter compact`；
  3. 构建 arm64 Release APK 并校验签名：
     ```powershell
     $env:JAVA_HOME = "D:\Java\JDK21"
     & "D:\Android\Sdk\build-tools\36.0.0\apksigner.bat" verify --print-certs build\app\outputs\flutter-apk\app-release.apk
     ```
  4. 记录 APK 大小与 SHA-256，创建 tag 与 GitHub Release 上传 APK，并同步更新本 `README.md` 版本状态。

## 当前已知问题

- 阅读器锁定竖屏，不支持横屏旋转或分屏
- 实验性 Vulkan GPU 卸载因机型驱动差异可能自动回退 CPU 推理
- 应用保留 `INTERNET` 权限以预留后续模型/词典下载，当前全部阅读、查词与翻译功能完全离线运行

## 版权与隐私说明

- 所有阅读、查词与本地推理功能完全离线运行。
- 本地测试样书 `samples/` 与工作台本地结果 `tool/playground_local/` 均在 `.gitignore` 中排除，严禁入库或上传。
