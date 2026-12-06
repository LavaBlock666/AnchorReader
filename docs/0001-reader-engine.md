# ADR 0001：阅读器引擎选择

> **状态更新（P0.8）**：本文记录的是 WebView + epub.js 选型。P0.4 已决定放弃 WebView，改为 Flutter 自绘 CanvasReader；本 ADR 仅作历史记录，文中“后续用 JS/DOM/CFI”的方案不再执行。

- 状态：已采用（P0.0）
- 日期：2026-12-01

## 背景

项目硬性要求：

1. 阅读位置与笔记锚点必须使用 EPUB CFI；
2. 按段落/块翻译；
3. 点击单词查词；
4. 不修改原始 EPUB；
5. 不要求从零实现 EPUB 渲染。

最初建议使用 `flutter_readium`（Readium）。实际核对 0.10.2 的公开 API 后，发现两处不满足：

- 其公开定位对象是 Readium Locator：`href + locations(position/progression/cssSelector/domRange) + text`，没有 CFI 字段；
- 阅读器是原生 Readium View，公开回调主要是 `onTextLocatorChanged`、`onTextSelected`、`applyDecorations`、`searchInPublication`，没有“按段落读取当前页文本”或“单击单词”的接口。

如果继续用 Readium，需要：

- 自写 Readium Locator ↔ CFI 映射；
- Fork Android 原生插件，暴露段落文本、单词点击和译文 DOM 注入；
- 长期维护原生补丁。

## 决策

采用 `flutter_epub_viewer` 2.2.1：

- 基于 epub.js + `flutter_inappwebview`，仍是成熟 EPUB 引擎，不是自写渲染器；
- 原生暴露 `startCfi` / `endCfi` / `initialCfi`；
- 暴露 `extractCurrentPageText()`、`extractText(startCfi, endCfi)`；
- 选区回调携带 CFI range；
- 支持 `addHighlight(cfi:)` / `addUnderline(cfi:)`；
- 阅读器在 WebView 中，后续可通过 JS/DOM 实现正文内联译文和点词。

## 后果

正面：

- CFI 从 P0 起就是唯一位置主键，不需要迁移；
- P0 可以用“当前页文本 + 双语面板”快速闭环；
- P2 笔记/高亮可直接用 CFI range；
- 不依赖 Readium 原生 fork。

负面：

- epub.js 比 Readium 老，复杂排版/固定版式的覆盖能力较弱；
- WebView 需要控制不可信脚本（`allowScriptedContent=false`）和本地服务器使用；
- 后续正文内联翻译需要写少量 JS 桥接代码。

## 备选

如果未来必须回到 Readium，保留 `ReaderPage` 作为唯一阅读器适配层，替换引擎时只改这一处；CFI 数据库字段不变。
