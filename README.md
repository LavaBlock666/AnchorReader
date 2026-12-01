# AnchorReader

离线优先的英文小说阅读器。目标是把英文小说中的专有名词、种族名和世界设定稳定地带进中文译文，而不是把整本书交给一个会反复改名的通用机翻。

**当前状态：P0.0 已通过（Windows 模型冒烟 + Android 15 模拟器 + Redmi K70 真机 EPUB/CFI 冒烟）。已连接真机为 16GB，8GB 设备验收仍待确认。**

## 已确定的技术栈

- Flutter 3.50.1 / Dart 3.14.0
- 阅读器：`flutter_epub_viewer` 2.2.1（epub.js + WebView，原生 CFI）
- 本地推理：`llamadart` 0.23.1（llama.cpp）
- 本地模型：`models/Hy-MT3-1.8B-Q8_0.gguf`
  - SHA-256：`03E246991A57D31FE01AC203331E032EABD327FFD0098E570411B811F6119AF8`
  - 1.78 GiB，Q8_0，`hunyuan-dense`
- 数据库：Drift + SQLite（P0.1 接入）
- 状态：Riverpod（P0.1 接入）

阅读器没有采用 `flutter_readium`，原因见 `docs/0001-reader-engine.md`：其公开 Locator 不是 CFI，且原生视图不暴露段落文本/单击单词接口。

## 本地运行

```powershell
# Flutter 在 D:\dev\flutter，Android SDK 在 D:\Android\Sdk
$env:JAVA_HOME = "D:\Java\JDK21"
$env:ANDROID_HOME = "D:\Android\Sdk"
# 仅首次下载 Gradle 时需要（见下方说明）；后续构建请移除该变量。
# $env:JAVA_TOOL_OPTIONS = "-Djavax.net.ssl.trustStoreType=WINDOWS-ROOT"

D:\dev\flutter\bin\flutter.bat pub get
D:\dev\flutter\bin\flutter.bat analyze
D:\dev\flutter\bin\flutter.bat test
D:\dev\flutter\bin\flutter.bat build apk --debug
```

> 首次下载 Gradle 时，当前网络的 `services.gradle.org` 需要 `JAVA_TOOL_OPTIONS=-Djavax.net.ssl.trustStoreType=WINDOWS-ROOT` 才能通过 PKIX。
> Gradle 9.5 下载完成后必须移除该变量，否则 Flutter Gradle 插件调用的新 Android CLI 会报 “problem accessing trust store”。
> 详细记录见 `docs/p0.0-report.md`。

APK 输出：

```
build/app/outputs/flutter-apk/app-debug.apk
```

当前 APK：

- Debug：274,098,271 bytes，包含 `arm64-v8a` / `x86_64` 的 llama.cpp 原生库。
- Release arm64：72,717,443 bytes（69.3 MiB），路径 `build/app/outputs/flutter-apk/app-release.apk`。
- Release 保留 `INTERNET` 权限：这是 `flutter_inappwebview` 初始化 WebView 的运行时要求；应用代码不发起外部网络请求。

## 模型冒烟

Windows CLI 冒烟（不经过 Flutter UI）：

```powershell
.\tool\run_model_smoke.ps1
```

这次实测结果：

```text
load_ms: 928
runtime: LlamaRuntime.llamaCpp
--- translation ---
在黎明前，艾莉亚·史塔克穿过结冰的院子。古老的众神从白杉树中注视着，风里飘来雪的气息。
--- end ---
gen_ms: 5029
finish: LlamaFinishReason.stop
tokens: prompt=105 output=34
```

该结果证明：模型、llama.cpp 架构、嵌入的 chat template 和“术语硬约束”可以在本机正常跑通。Android 应用内加载在 P0.2 接入并做真机验收。

## 真机

- 目标验收设备：8GB Android 真机。
- 已连接并完成功能冒烟：Redmi K70（Android 16，系统报告约 16GB，不是 8GB）。
- 安装：

```powershell
adb install -r build\app\outputs\flutter-apk\app-release.apk
```

真机截图见 `docs/screenshots/05-real-home.webp` 至 `08-real-cfi-restored.webp`。

## P0.0 已完成

- Flutter 3.50.1 安装与校验
- Android SDK 36 / build-tools 36.0.0 / platform-tools / NDK 28.2.13676358
- Flutter 工程初始化，包名 `com.anchorreader.app`
- `flutter_epub_viewer` + `llamadart` 依赖接入
- 内置 3 章英文 EPUB 样书（CFI 可恢复）
- Windows 模型冒烟：Hy-MT3 Q8_0 成功输出中文
- `flutter analyze` / `flutter test` 通过
- Debug APK 构建成功并安装到 Android 15 模拟器；arm64 release APK 构建成功
- EPUB 分页、CFI 保存/恢复通过；截图见 `docs/screenshots/`
- Gradle PKIX、Android NDK、llamadart 原生 bundle 问题已处理

### 冒烟截图

![书架](docs/screenshots/01-home.png)

![阅读器](docs/screenshots/02-reader.png)

![CFI 恢复](docs/screenshots/04-cfi-restored.png)

## 下一步（P0.1）

1. Drift 数据库与迁移
2. EPUB 导入服务（保留原始文件只读 + SHA-256）
3. 书架持久化
4. CFI 阅读进度持久化与字号变化后的恢复验收
5. 8GB 真机 EPUB/CFI 冒烟记录
