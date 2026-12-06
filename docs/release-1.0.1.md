# AnchorReader 1.0.1

离线优先的英文小说阅读器，P0.8 发布版。

## 下载

- APK：`AnchorReader-1.0.1-arm64.apk`
- SHA-256：`845727d36d081e1dca1a3b8d851fd8e17ad8be7978db445d6cd2a5390a422c10`
- 架构：arm64-v8a
- 最低系统：Android 7.0（minSdk 24）

## 本版内容

- 正式 Release 签名（CN=AnchorReader）
- 锁定竖屏，修复键盘弹出导致书籍文本重排的问题
- 移除旧 WebView 阅读器与 flutter_epub_viewer 依赖
- 查词弹窗：高亮、拖动/缩放、术语库/词典/翻译/笔记菜单、菜单排序与默认展开
- 词典：ECDICT 迷你库，支持词形还原、词性/难度标签、单飞初始化与原子更新
- 术语库：本书/合集作用域、错误变体、强制匹配大小写、与已收藏单词共用笔记
- 已收藏单词：全局收藏、区分大小写、术语库优先释义、全屏详情、刷新释义
- 翻译：超时取消、模型缓存标识、缓存清理入口
- 导入：EPUB 快速校验、300MB 上限、isolate 哈希
- 数据库 schema v5

## 安装

1. 下载 APK 并允许“安装未知应用”；
2. 安装后首次启动会自动准备内置样书；
3. 如需翻译，把 Hy-MT3-1.8B-Q8_0.gguf 放到：
   - 应用内通过“设置 → 导入 GGUF 模型”，或
   - `/data/local/tmp/Hy-MT3-1.8B-Q8_0.gguf`

模型不包含在 APK 中。

## 已知问题

- EPUB 解析仍在主 isolate，超大 EPUB 打开可能短暂卡顿；
- 关闭书籍后模型仍驻留内存（后续版本处理）；
- 词典数据来自较早的 ECDICT 基础版；
- 应用保留 INTERNET 权限，预留给后续内置下载，当前功能本身离线。

## 校验

```bash
sha256sum AnchorReader-1.0.1-arm64.apk
```

应得到上面的 SHA-256。
