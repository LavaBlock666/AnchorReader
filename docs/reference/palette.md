# AnchorReader 调色板

当前统一入口：[lib/app/palette.dart](../../lib/app/palette.dart)。

## 全局色

| 数值名 | 色值 | 语义 | 当前使用 |
|---|---|---|---|
| color1 | #99714E | brand / 主色 | 主页标签栏、文本内链接、主题 seed、主要按钮/强调 |
| color2 | #2B2118 | ink / 主文字 | 标题、正文、深色图标 |
| color3 | #F6F0E4 | paper / 纸面 | 页面背景、标签选中背景、主色上的文字 |
| color4 | #FFFFFF | surface / 浅表面 | 卡片、弹窗表面 |
| color5 | #3A4A5A | translation / 译文强调 | 译文/次要强调的语义色（预留） |

## 封面兜底色板

在尚未提取真实封面图时，书籍封面按 SHA/标题从以下色板取色：

| 序号 | 色值 |
|---|---|
| cover1 | #99714E |
| cover2 | #3F5D55 |
| cover3 | #5A4B6B |
| cover4 | #6B3A3A |
| cover5 | #2F4F6F |
| cover6 | #6B5A2F |

注意：主页标签栏固定使用 color1，不再从当前书籍封面取色；封面颜色只用于书籍卡片。

## 阅读器主题（独立于 App 主题）

阅读器允许按书切换背景/文字，属于阅读排版预设：

| 主题 | 背景 | 原文 | 译文 |
|---|---|---|---|
| 纸白 | #FFFFFF | #1F1F1F | #3A4A5A |
| 羊皮纸 | #F6ECD8 | #3B2F1F | #5A4630 |
| 夜间 | #15181C | #D5D8DC | #A9B4C0 |

这些值目前仍在 [reader_interaction.dart](../lib/domain/reader/reader_interaction.dart) 的 readerThemePresets 中，后续接入全局主题时再迁移。

## 主题接口

- buildAnchorTheme({AnchorColors colors = AnchorColors.light})：生成主题；
- AnchorColors 是 ThemeExtension，页面通过 AnchorColors.of(context) 读取语义色；
- 需要新颜色时优先加语义字段，而不是在页面写 Color(0x...)；
- 自定义主题后续只需构造新的 AnchorColors 并传入 buildAnchorTheme，再持久化即可。

## 当前仍保留的例外

- 阅读器主题预设（纸白/羊皮纸/夜间）；
- EPUB 内联样式给出的 block.colorValue；
- 弹窗阴影 Colors.black.withValues(alpha: 0.10)；
- 模型/错误提示等系统语义色（SnackBar/红/绿）。

目标：除上述例外，所有页面颜色都从 AppPalette/AnchorColors 获取。
