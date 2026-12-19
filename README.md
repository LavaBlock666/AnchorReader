# AnchorReader

离线优先的英文小说阅读器。目标是把英文小说中的专名、种族名和世界设定稳定地带进中文译文，而不是把整本书交给会反复改名的通用机翻。

**当前版本：1.0.3（P1.0–P1.21、P2.1–P2.13 已完成，GitHub Releases）**

## 技术栈

- Flutter 3.50.1 / Dart 3.14
- 阅读器：自绘 CanvasReader（EPUB Isolate 解析与 L1/L2 文档缓存，行级分页引擎 v2 + ScrollablePositionedList 滚动）
- 本地推理：llamadart（llama.cpp CPU / 实验性 Vulkan GPU 回退，Hy-MT3-1.8B-Q8_0，支持 KV Prefix Cache、Q8_0 KV 量化与 FlashAttention）
- 数据库：Drift + SQLite，schemaVersion = 12
- 状态：Riverpod
- 词典：内置 ECDICT 迷你库（57,829 词条，约 12.0 MB），支持词形还原、词性/难度标签与标点语义保留查词
- 字体：内置 6 款 SIL OFL 1.1 开源字体（Literata / EB Garamond / Inter / JetBrains Mono / 霞鹜文楷 Lite / 朱雀仿宋）+ 本地 `.ttf`/`.otf`/`.ttc` 手动导入
- 发布：GitHub Releases，arm64 APK

## 功能

- 书架：EPUB 导入复制、SHA-256 去重、封面提取与自定义/文字封面联动主题色、合集分组、**最近阅读 / 添加时间 / 书名 / 阅读进度** 4 维排序持久化、多标签管理与交集筛选、删除不影响原文件
- 阅读：竖屏锁定、左右分页 / 上下滚动（跨分辨率 1 物理像素平滑防抖、逻辑章节进度与标题居中选项、章首首字母下沉、隐藏/过短页内链接屏蔽）、排版预设与边距/行距/段距/首行缩进/连字符/对齐控制、底部 5 段式快速翻页/跳转与拖动历史栈、右侧全书原文搜索抽屉与顶部双向同步悬浮搜索条、图片点击预览、书签与持续高亮、左侧「目录 / 书签 / 阅读笔记」三栏抽屉
- 高级修复与编辑：启发式断段修复（非终结标点与未闭合引号递归收敛）、独立「段落编辑模式」（拆分/合并/编辑/撤销重做、书内修订层、覆盖书架副本与导出新 EPUB）
- 主题、字体与译文样式：全局暖纸 / 纸白 / 护眼绿 / 夜间 + 单槽自定义主题（冷启动原生/Flutter 同步）；界面/正文/译文三级字体继承与 CTeX 译文斜体区别模式（仿宋/文楷互配）；翻译块支持引用 / 卡片 / 淡底 / 淡化 / 高对比 5 种即时切换风格、独立排版与术语高亮轻点查改卡片
- 翻译：按句拆分渐进翻译与译文块按句展开、单句术语上限可配置（5–30）、术语属性与注释注入、自动批量覆盖引用/列表/表格（排除标题）、句内局部 `<i>`/`<b>` 标签映射、章节共享前缀 KV-Cache 复用、滑动前文上下文、世界书（1000 字上限）、4 档翻译风格与温度调节、翻译偏好与按模型 Prompt 模板、全语种串语低温自动重译、性能三档 presets / 温控降速 / 切后台暂停 / 退出自动卸载、单击仅重译单句
- 查词：单击/双击取词（单击剥离 `'s` 所有格）与正文/弹窗多选、自定义查词 Token 规则模板、查词窗口排序显隐与默认展开双入口、可拖动/缩放弹窗、汉语/英语/专业释义、词形变换、难度、翻译
- 术语与译风三合一页：整合「术语库 / 世界书 / 翻译偏好」，支持固定术语与「译法建议（软引导）」双模式、本书/合集作用域、类型与附加选项、英文别名、错误变体、强制匹配大小写、中文双表 XLSX / CSV 三合一批量导入导出与模板、快捷编辑、检索排序
- 学习笔记与已收藏内容：阅读笔记（书内高亮）与学习笔记（术语/查词）独立管理并支持排序与自定义时间戳；已收藏内容全局唯一约束（区分大小写）、长文本渐变防溢出、术语库优先释义
- 维护：设置分为「阅读 / 布局 / 翻译」三区，支持清理本书译文缓存、全量应用数据 ZIP 导出（高级模式，自动排除 `.gguf` 模型与内置词典/缓存）与中文化系统交互菜单

## 目录

```
lib/app            应用入口、主题、Providers
lib/core/db        Drift 数据库与表
lib/core/widgets   通用组件（FixedViewport）
lib/data           模型、仓库、服务（EPUB/词典/翻译/模型）
lib/domain         领域模型与纯逻辑（术语匹配、翻译提示词/后处理）
lib/features       library / reader / glossary / favorites / settings / translation
assets/dict        内置词典 SQLite
docs               阶段报告
tool               词典构建、快速构建安装脚本
```

## 本地运行

```powershell
# Flutter 在 D:\dev\flutter，Android SDK 在 D:\Android\Sdk
$env:JAVA_HOME = "D:\Java\JDK21"
$env:ANDROID_HOME = "D:\Android\Sdk"

D:\dev\flutter\bin\flutter.bat pub get
D:\dev\flutter\bin\dart.bat run build_runner build
D:\dev\flutter\bin\flutter.bat analyze
D:\dev\flutter\bin\flutter.bat test
```

日常增量构建（依赖未变化）：

```powershell
D:\dev\flutter\bin\flutter.bat build apk --release --target-platform android-arm64 --no-pub
```

一键构建→安装→启动：

```bash
tool/fast_cycle.sh debug <serial>
```

## 模型

应用按以下顺序查找 `Hy-MT3-1.8B-Q8_0.gguf`：

1. 设置页导入后保存的路径；
2. 应用外部私有目录 `Android/data/com.anchorreader.app/files/models/`；
3. 应用内部目录 `files/models/`；
4. 开发旁路 `/data/local/tmp/`。

模型不打包进 APK。开发期可：

```powershell
adb push models\Hy-MT3-1.8B-Q8_0.gguf /data/local/tmp/
```

或使用设置页“导入 GGUF 模型”。部分 HyperOS/MIUI 文件选择器会隐藏未知扩展名，此时使用 adb 旁路。

## 词典

- 运行时资产：`assets/dict/ecdict_mini.db`
- 首次查词复制到应用私有目录，只读打开
- 构建脚本：`tool/build_ecdict.py`，需要根目录 `dict/ecdict.csv`（未入库）
- 运行时按资产 SHA-256 生成词典缓存文件名，更新资产后会自动替换并清理旧副本
- 筛选规则：带考试标签或 BNC/FRQ ≤ 50000
- 词条来源 ECDICT（MIT），数据版本较早；如需更新，重新生成并提升 `DictionaryService._version`

## Release 签名

- keystore：`android/anchor-release.jks`（已 gitignore）
- 配置：`android/key.properties`（已 gitignore，包含密码，请自行备份）
- `build.gradle.kts` 从 `key.properties` 读取 release 签名
- 换正式签名后不能覆盖安装 Debug 签名版本，需要卸载重装

## 发布到 GitHub Releases

1. 更新 `pubspec.yaml` 的 version / build number；
2. 构建 arm64 release APK；
3. 校验：

```powershell
$env:JAVA_HOME = "D:\Java\JDK21"
& "D:\Android\Sdk\build-tools\36.0.0\apksigner.bat" verify --print-certs build\app\outputs\flutter-apk\app-release.apk
```

4. 记录 APK 大小与 SHA-256；
5. 在 GitHub 创建 tag（如 `v1.0.3`）与 Release，上传 APK，附更新说明、模型放置方法和已知问题。

## 当前已知问题

- 阅读器锁定竖屏，不支持旋转/分屏
- 实验性 Vulkan GPU 卸载因机型驱动差异可能自动回退 CPU 推理
- 应用保留 `INTERNET` 权限，预留给后续内置下载，当前所有阅读与翻译功能完全离线

## 文档

- [P0.0 环境](docs/p0.0-report.md)
- [P0.1 持久化](docs/p0.1-report.md)
- [P0.2 本地翻译](docs/p0.2-report.md)
- [P0.2.1 合集与术语](docs/p0.2.1-report.md)
- [P0.2.2 阅读与内嵌翻译](docs/p0.2.2-report.md)
- [P0.2.3 术语选项](docs/p0.2.3-report.md)
- [P0.3 译文编辑与连续翻译](docs/p0.3-report.md)
- [P0.4 滚动模式](docs/p0.4-report.md)
- [P0.5–P0.7 历史整理](docs/p0.5-p0.7-report.md)
- [P0.8 发布整理](docs/p0.8-report.md)
- [调色板](docs/palette.md)
- [P1.0 主页清理](docs/p1.0-report.md)
- [P1.1 主页导航与导入](docs/p1.1-report.md)
- [P1.2 设置三分区](docs/p1.2-report.md)
- [P1.3 翻页排版](docs/p1.3-report.md)
- [P1.4+ 排版与分页重写规划](docs/p1.4-typography-pagination-plan.md)
- [P1.4.1 排版设置基础](docs/p1.4.1-report.md)
- [P1.4.2 分页引擎 v2](docs/p1.4.2-report.md)
- [P1.14–P1.15 术语库与批量/快捷编辑](docs/p1.14-p1.15-report.md)
- [P1.19–P1.21 全局主题、译文样式与交互打磨](docs/p1.19-p1.21-report.md)
- [安全与稳定性审计修复](docs/security-stability-audit.md)
- [后续开发规划 / 路线图](docs/roadmap.md)
- [P2 阶段总体规划](docs/p2-plan.md)
- [P2.1–P2.13 阶段报告](docs/p2.13-report.md)（含 [P2.8 书架与收藏迁移](docs/p2.8-report.md) 等）
- [1.0.1 发布说明](docs/release-1.0.1.md)
- [1.0.2 发布说明](docs/release-1.0.2.md)
- [1.0.3 发布说明](docs/release-1.0.3.md)
