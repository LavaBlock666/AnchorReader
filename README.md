# AnchorReader

离线优先的英文小说阅读器。目标是把英文小说中的专名、种族名和世界设定稳定地带进中文译文，而不是把整本书交给会反复改名的通用机翻。

**当前版本：1.0.1（P0.8 已完成，GitHub Releases）**

## 技术栈

- Flutter 3.50.1 / Dart 3.14
- 阅读器：自绘 CanvasReader（EPUB 解析为 blocks，TextPainter 分页 + ScrollablePositionedList 滚动）
- 本地推理：llamadart（llama.cpp CPU，Hy-MT3-1.8B-Q8_0）
- 数据库：Drift + SQLite，schemaVersion = 5
- 状态：Riverpod
- 词典：内置 ECDICT 迷你库（57,841 词条，约 12 MB），支持词形还原、词性/难度标签
- 发布：GitHub Releases，arm64 APK

## 功能

- 书架：EPUB 导入复制、SHA-256 去重、合集分组、最近阅读排序、删除不影响原文件
- 阅读：竖屏锁定、左右分页 / 上下滚动、字号、主题、亮度、翻页手势、音量键翻页、目录、进度恢复
- 翻译：按段落本地翻译、术语库注入、错误变体修复、译文缓存、用户编辑译文、连续翻译
- 查词：单击/双击取词、高亮、可拖动/缩放弹窗、汉语/英语/专业释义、词形变换、难度、翻译
- 术语库：本书/合集作用域、类型与附加选项、错误变体、强制匹配大小写、笔记
- 已收藏单词：全局收藏、区分大小写、术语库优先释义、刷新释义、全屏详情、笔记
- 笔记：术语库与已收藏单词同一份数据
- 维护：阅读设置内可清理本书译文缓存
- 查词菜单：显示/隐藏、拖动排序、默认展开数量，设置持久化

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
5. 在 GitHub 创建 tag（如 `v1.0.1`）与 Release，上传 APK，附更新说明、模型放置方法和已知问题。

## 当前已知问题（P0.8 检查）

- 发布签名、备份策略已配置；仍需最终发布前复核证书与版本号
- 关闭书籍后模型仍驻留内存（计划后续处理）
- 阅读器已锁定竖屏，不再支持旋转/分屏
- 已收藏单词唯一约束尚未添加（当前靠先查后插）
- EPUB 解析仍在主 isolate（P1）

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
- [P1.14–P1.15 术语库与批量/快捷编辑](docs/p1.14-p1.15-report.md)
- [P1.4.2 分页引擎 v2](docs/p1.4.2-report.md)
- [后续开发规划 / P1.x](docs/roadmap.md)
- [1.0.1 发布说明](docs/release-1.0.1.md)
