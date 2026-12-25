# AnchorReader 1.0.2

离线优先的英文小说阅读器，聚焦自绘排版、全局主题/译文样式定制、标点不敏感查词与术语匹配及安全稳定性加固。

## 下载

- APK：`AnchorReader-1.0.2-arm64.apk`
- 大小：`84,787,049` 字节（约 80.9 MiB）
- SHA-256：`A22141467C7C32E0B8FE03A9E1709A5BAEFD239EBC8DB31FED7752B1DCC0307F`
- 版本：`versionName 1.0.2` / `versionCode 3`
- 架构：`arm64-v8a`
- 最低系统：Android 7.0（`minSdk 24`，`targetSdk 36`）

## 本版内容

### 查词与术语匹配忽略标点符号
- 新增统一标点与空白归一化工具（`PunctuationNormalizer`），处理弯/直引号与撇号、连字符/破折号、句号/逗号等 Unicode 标点、软连字符/零宽字符及不换行空格（NBSP）。
- 翻译术语匹配（`TermMatcher`）支持忽略标点符号差异与标点作词分隔符变体（如 `Night's Watch` ↔ `Night’s Watch`、`Dr. Watson` ↔ `Dr Watson` / `Dr.Watson`、`Shadow-King` ↔ `Shadow King`、`O'Brien` ↔ `O’Brien` / `OBrien`、`U.S.A.` ↔ `USA`），同时保留词边界与单条术语大小写敏感规则。
- 点击查词与术语库检索（`GlossaryRepository.findMatchingTermForBook`、查词取词与快照清洗）支持弯撇号英文词、剥离首尾标点（保留 `i.e.` 等多点缩写）以及忽略内部标点匹配词典与术语。

### 主题、译文样式与阅读交互（P1.0–P1.21）
- 全局主题覆盖全应用与工具栏（暖纸 / 纸白 / 护眼绿 / 夜间 + 单槽自定义主题），支持冷启动原生/Flutter 主题同步与文字封面联动主色/主文字色。
- 翻译块支持 **引用 / 卡片 / 淡底 / 淡化 / 高对比** 5 种预设即时切换，不改变翻译缓存键。
- 行级分页引擎 v2 与上下滚动 1 物理像素防抖平滑对齐、邻章错峰预取、状态栏与进度信息排布、EPUB 首行缩进、悬浮高亮菜单、书签与持续高亮、左侧「目录 / 书签 / 阅读笔记」三栏抽屉，以及阅读笔记与学习笔记拆分。
- 数据库升级至 `schemaVersion = 8`。

### 安全与稳定性修复
- 修复含英文撇号（如 `O'Brien`）词条删除书籍时的 SQLite 语句拼接崩溃风险，改用参数化查询并同步清理书籍级翻译模式配置。
- 修复 `TranslationService` 模型缓存标识中未等待文件长度 `Future` / 误插值方法闭包导致缓存键失真的问题。
- 为 `.xlsx` 术语导入列引用增加上限保护，防止畸形列号引发超大内存分配。
- 为模型导入 `.part` 临时文件增加异常清理保护，并补齐 `TextPainter` 与词典 `LIKE` 转义处理。

## 安装

1. 下载 `AnchorReader-1.0.2-arm64.apk` 并允许“安装未知应用”（如从 1.0.1 正式签名版本升级可直接覆盖安装）；
2. 安装后首次启动会自动准备内置样书；
3. 如需本地翻译，将 `Hy-MT3-1.8B-Q8_0.gguf` 放入：
   - 应用内“设置 → 导入 GGUF 模型”，或
   - `/data/local/tmp/Hy-MT3-1.8B-Q8_0.gguf`。

模型不包含在 APK 中。

## 已知问题

- 关闭书籍后本地模型仍驻留内存（后续版本优化）；
- 阅读器已锁定竖屏，不支持旋转/分屏；
- EPUB 正文解析仍在主 isolate，超大书籍首次打开可能短暂卡顿；
- 应用保留 `INTERNET` 权限，预留给后续内置下载，当前所有阅读与翻译功能完全离线。

## 校验

```powershell
Get-FileHash dist\AnchorReader-1.0.2-arm64.apk -Algorithm SHA256
```

应得到 SHA-256：`A22141467C7C32E0B8FE03A9E1709A5BAEFD239EBC8DB31FED7752B1DCC0307F`。
