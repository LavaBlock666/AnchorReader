# AnchorReader

离线优先的英文小说阅读器。目标是把英文小说中的专有名词、种族名和世界设定稳定地带进中文译文，而不是把整本书交给一个会反复改名的通用机翻。

**当前状态：P0.1 通过（Drift 持久化书架、EPUB 导入、CFI 进度、字号恢复）。P0.2（本地翻译）尚未开始。**

## 技术栈

- Flutter 3.50.1 / Dart 3.14.0
- 阅读器：`flutter_epub_viewer` 2.2.1（epub.js + WebView，原生 CFI）
- 本地推理：`llamadart` 0.23.1（llama.cpp，P0.2 接入）
- 数据库：Drift + SQLite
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
D:\dev\flutter\bin\flutter.bat build apk --release --target-platform android-arm64
```

首次下载 Gradle 时若出现 PKIX 错误，可临时设置：

```powershell
$env:JAVA_TOOL_OPTIONS = "-Djavax.net.ssl.trustStoreType=WINDOWS-ROOT"
```

Gradle 下载完成后必须移除该变量，否则 Android CLI 会报 “problem accessing trust store”。详见 `docs/p0.0-report.md`。

## APK

| 产物 | 大小 | 用途 |
|---|---:|---|
| `build/app/outputs/flutter-apk/app-release.apk` | 70.2 MiB | Redmi K70 / arm64 真机 |
| `build/app/outputs/flutter-apk/app-debug.apk` | 约 261 MiB | 模拟器/调试 |

当前 release SHA-256：

```text
A9828FA896D3B0F0FEEA7CF754B3D5B9A757FAFE0C2E9DBC01DD84A983404913
```

Release 保留 `INTERNET` 权限：这是 WebView 初始化的运行时要求；应用代码不发起外部网络请求。详见 P0.1 报告。

## P0.1 已完成

- Drift schema v1：`books` / `reading_progress` / `app_settings`
- 内置样书首次启动自动入库
- EPUB 导入：复制到应用私有目录、SHA-256 去重、原文件不改
- 书架按最近阅读排序，显示作者/大小/进度
- CFI 进度防抖保存，force-stop 后重启恢复
- 字号持久化；18pt → 24pt 后保持同一 CFI 锚点
- `flutter analyze` 通过，6 个测试通过

### 截图

![书架持久化](docs/screenshots/12-p01-final-shelf.webp)

![字号 24 恢复](docs/screenshots/10-p01-font24-restored.webp)

![导入的英文 EPUB](docs/screenshots/11-p01-imported-reader.webp)

## 已知问题

- 导入时还没有解析 OPF 元数据，作者显示“未知作者”，标题来自文件名。
- 一个第三方 EPUB（《特殊旅馆》）导入后阅读器空白；我们自造的英文 EPUB 正常。P0.2 会在导入时校验 ZIP/container/OPF，并对不支持的 EPUB 明确报错。
- 分组/标签/排序、查词、笔记、世界书尚未实现。

## 文档

- [P0.0 环境与冒烟](docs/p0.0-report.md)
- [P0.1 持久化报告](docs/p0.1-report.md)
- [阅读器选型 ADR](docs/0001-reader-engine.md)

## 下一步（P0.2）

模型导入/加载、翻译队列、术语表、选择性注入、Prompt 预算、双语面板。
