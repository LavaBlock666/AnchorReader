# AnchorReader

离线优先的英文小说阅读器。目标是把英文小说中的专有名词、种族名和世界设定稳定地带进中文译文，而不是把整本书交给一个会反复改名的通用机翻。

**当前状态：P0.4 通过（滚动模式修复：连续上下滚动、可上滚、位置恢复）；P0.5–P0.8 待实施。**

## 技术栈

- Flutter 3.50.1 / Dart 3.14.0
- 阅读器：`flutter_epub_viewer` 2.2.1（epub.js + WebView，原生 CFI）
- 本地推理：`llamadart` 0.23.1（llama.cpp CPU）
- 数据库：Drift + SQLite，schemaVersion = 4
- 状态：Riverpod
- 本地模型：`models/Hy-MT3-1.8B-Q8_0.gguf`
  - SHA-256：`03E246991A57D31FE01AC203331E032EABD327FFD0098E570411B811F6119AF8`
  - 1.78 GiB，Q8_0，`hunyuan-dense`

阅读器没有采用 `flutter_readium`，原因见 `docs/0001-reader-engine.md`。

## 本地运行

```powershell
# Flutter 在 D:\dev\flutter，Android SDK 在 D:\Android\Sdk
$env:JAVA_HOME = "D:\Java\JDK21"
$env:ANDROID_HOME = "D:\Android\Sdk"

D:\dev\flutter\bin\flutter.bat pub get
D:\dev\flutter\bin\dart.bat run build_runner build
D:\dev\flutter\bin\flutter.bat analyze
D:\dev\flutter\bin\flutter.bat test
# 增量构建：跳过 pub get；Gradle 缓存/并行已在 android/gradle.properties 开启
D:\dev\flutter\bin\flutter.bat build apk --release --target-platform android-arm64 --no-pub
```

首次下载 Gradle 时若出现 PKIX 错误，可临时设置：

```powershell
$env:JAVA_TOOL_OPTIONS = "-Djavax.net.ssl.trustStoreType=WINDOWS-ROOT"
```

Gradle 下载完成后必须移除该变量，否则 Android CLI 会报 “problem accessing trust store”。详见 `docs/p0.0-report.md`。

## 模型安装

应用按以下顺序查找 `Hy-MT3-1.8B-Q8_0.gguf`：

1. 设置页导入后保存的模型路径；
2. 应用外部私有目录 `Android/data/com.anchorreader.app/files/models/`；
3. 应用内部目录 `/data/user/0/com.anchorreader.app/files/models/`；
4. 开发期旁路：`/data/local/tmp/Hy-MT3-1.8B-Q8_0.gguf`。

当前 Redmi K70 的模型位于内部目录（1.78 GiB）。开发期最可靠的旁路是：

```powershell
adb push models\Hy-MT3-1.8B-Q8_0.gguf /data/local/tmp/
```

设置页也提供“导入 GGUF 模型”；部分 HyperOS/MIUI 文件选择器会隐藏未知扩展名，此时使用上面的 adb 旁路。模型不打包进 APK。

## APK

| 产物 | 大小 | 用途 |
|---|---:|---|
| `build/app/outputs/flutter-apk/app-release.apk` | 73.0 MiB (76,585,307 B) | Redmi K70 / arm64 真机 |
| `build/app/outputs/flutter-apk/app-debug.apk` | 约 261 MiB | 调试 |

当前 release SHA-256：

```text
8278A2794CCDD45DA5D4CB568ECEB313F1908025C29ECC7F733E24198C2E350E
```

Release 保留 `INTERNET` 权限：这是 WebView 初始化的运行时要求；应用代码不发起外部网络请求。

## P0.2 已完成

- Drift schema v3：`glossary_terms` / `term_variants` / `translations` / 合集与自定义术语选项，从旧 schema 迁移保留书架、CFI 与字号。
- 模型管理：GGUF 路径解析、应用内复制、内部/外部/tmp 回退，设置页显示状态。
- 本地翻译：`llamadart` CPU、4 线程、mmap、4096 上下文、单条用户消息。
- 术语库：人名/地名/组织/专名，本书或全局作用域，性别/种族/地区/组织类型、错误变体、启停。
- 匹配：字符 Trie 最长匹配、非重叠、词边界，避免 `Will` 命中 `William`。
- Prompt：按 Hy-MT3 官方术语模板，中文指令、无 system prompt、无 few-shot 示例；术语 ≤10 条、单条 ≤150 字符、Prompt 硬上限 12000 字符。
- 后处理：清除模型回显的词汇表/来源标签/前言；错误变体替换；漏译专名警告。
- 内嵌翻译：双击正文段落，在段落下方显示该段译文；译文缓存与术语修改失效沿用原逻辑；缓存命中直接显示。
- 阅读模式：菜单可切换左右翻页 / 上下滚动；设置持久化，切换时用 CFI 重新定位。
- 性能：控制栏改为覆盖层，不再改变 WebView 尺寸；滚动时只更新进度 ValueNotifier，不重建阅读器，减少频闪。
- 返回动画：Android 关闭预测性返回回调，避免 HyperOS 预测性返回与 Flutter 路由冲突。
- 翻译风格接口：`TranslationStyle` 已接入 Prompt 与缓存键，当前默认文学风格，后续可加风格选择。
- 书架合集：新建/重命名/删除合集，书籍移动，合集内书籍分组；删除书籍只删应用内副本、进度和术语。
- 术语作用域：本书 / 本合集；合集术语对该合集内所有书生效，本书术语优先。
- 术语选项：默认无附加选项（角色名也不再默认“性别”）；种族、阵营等通过“附加选项”添加，并按本书/本合集 + 类型记忆。
- 选项值复用：填过的值（如 male / female）会记住，下次同类型术语可直接下拉选择，也可输入新值。
- 附加选项可移除：只影响新建术语的字段列表，已保存术语的值不受影响。
- 支持自定义新类型。
- 测试：35 个单元/数据库/Widget 测试通过，`flutter analyze` 无问题。

### 截图

![P0.2 书架](docs/screenshots/13-p02-shelf.webp)

![模型状态](docs/screenshots/14-p02-model-found.webp)

![术语库](docs/screenshots/15-p02-glossary.webp)

![双语对照](docs/screenshots/16-p02-bilingual.webp)

![译文缓存](docs/screenshots/17-p02-cache.webp)

## P0.3 新增

- 内嵌译文编辑：保存为用户译文，后续缓存命中优先返回编辑版本。
- 错误变体修复统计：术语卡片显示每个变体被自动修复的次数。
- 连续翻译：向后翻译 5 页，带进度/停止；已完成段落走缓存，支持断点续译。
- 翻译风格：文学 / 直译，持久化并参与缓存键。

## P0.4 新增

- 滚动模式改为加载期 flow：切换时 keyed 重建视图并恢复 CFI，不再调用运行时 `setFlow`。
- 打开书籍前读取显示设置，视图只创建一次，避免 release 启动重建空白。
- 滚动桥：把 iframe 内的拖拽转发给 epub.js stage 容器，带简易惯性；选区手势交给原生。
- 锚点补偿：滚动模式用 `rendition.getRange(cfi)` 精确恢复位置。
- 菜单新增“滚动诊断”（flow/axis/scrollTop/iframe 溢出）。

## P0.1 保留能力

- EPUB 导入复制到私有目录、SHA-256 去重、原文件不改；
- 书架按最近阅读排序；
- CFI 防抖保存与重启恢复；
- 字号持久化，字号变化保持同一 CFI 锚点。

## 已知问题

- HyperOS 文件选择器可能只显示文档类文件，导致“导入 GGUF 模型”看不到 `.gguf`；使用 `adb push /data/local/tmp/`。
- 内嵌译文以浮层卡片显示在段落下方，不重排正文以保护 CFI；后续可做真正的 DOM 内联并处理 CFI 稳定性。
- 尚未实现整章/20 段批量任务、局部译文编辑和世界书（P0.3/P1）。
- 第三方 EPUB 的 ZIP/container/OPF 预校验尚未加入；《特殊旅馆》在当前 debug 构建可打开，但仍需导入期校验。
- 16GB Redmi K70 上 release 加载模型后 PSS 约 4.27 GB（RSS 4.49 GB）；长时间稳定性测试在 P3。
- 旧版“全局”术语仍作为兼容数据保留，卡片显示“全局（旧）”；新建术语只能选本书或本合集。

## 文档

- [P0.0 环境与冒烟](docs/p0.0-report.md)
- [P0.1 持久化报告](docs/p0.1-report.md)
- [P0.2 本地翻译报告](docs/p0.2-report.md)
- [P0.2.1 合集与术语变更](docs/p0.2.1-report.md)
- [P0.2.2 阅读与内嵌翻译](docs/p0.2.2-report.md)
- [P0.2.3 术语选项与已填值复用](docs/p0.2.3-report.md)
- [P0.3 译文编辑与连续翻译](docs/p0.3-report.md)
- [P0.4 滚动模式修复](docs/p0.4-report.md)
- [阅读器选型 ADR](docs/0001-reader-engine.md)

## 下一步

P0.5：阅读交互层（工具栏自动收起、手势映射、侧边/音量翻页、亮度、主题）。

之后依次 P0.6–P0.8。


## 构建速度

- `android/gradle.properties` 已开启 `org.gradle.caching`、`parallel`、`configureondemand`，worker 上限 16。
- 日常增量构建加 `--no-pub`（依赖没变时跳过 pub get）。
- 一键「构建→安装→启动」：`tool/fast_cycle.sh debug f2d59636`。
- 实测（28 核主机）：debug 增量约 12–14s，release 增量约 10s（此前 30–110s）。
