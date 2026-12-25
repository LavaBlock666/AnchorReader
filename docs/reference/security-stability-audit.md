# 代码安全与稳定性审计修复报告（2026-12-14）

## 一、路线图清理
- 更新 [`docs/roadmap.md`](../plans/roadmap.md)：删除原 `P1.22` 至 `P1.26` 待办规划条目，保留已完成至 `P1.21` 的基线，等待后续重新规划。

---

## 二、检出漏洞与修复清单

| 级别 | 位置 | 问题描述 | 修复方式 |
|---|---|---|---|
| **高危 / SQL 注入与崩溃** | [`lib/data/repositories/book_repository.dart`](../../lib/data/repositories/book_repository.dart) | `deleteBook` 将词条 `word` 直接拼入 SQLite `LIKE 'word.note.%.$escaped'` 语句；若术语或收藏词含单引号（如 `O'Brien`、`don't`），删书会直接触发 SQLite 语法错误崩溃并存在注入风险；同时遗漏清理 `translation.mode.$bookId`。 | 改为参数化绑定 `customStatement("DELETE FROM app_settings WHERE key LIKE ? ESCAPE '\\'", ['word.note.%.$escaped'])`，并补充删除 `translation.mode.$bookId`。 |
| **高危 / 缓存键损坏** | [`lib/data/services/translation_service.dart`](../lib/data/services/translation_service.dart) | `ensureModel` 中 `_modelId` 未 `await file.length()`，将 `Future<int>` 对象字符串写入缓存键；`_translateBlocks` 兜底路径更是直接插值 `model.length` 方法闭包，导致模型文件大小变化无法使旧缓存失效。 | 统一改为 `await file.length()` 与 `await model.length()`，记录真实字节大小。 |
| **中高 / OOM 风险** | [`lib/domain/glossary/glossary_xlsx_codec.dart`](../../lib/domain/glossary/glossary_xlsx_codec.dart) | 解析 `.xlsx` 单元格列引用（如 `r="ZZZZ1"`）未设上限，畸形或恶意表格会触发超大数组分配导致内存溢出。 | 增加 `_maxXlsxColumns = 256` 上限保护，超限列在解析阶段提前截断并跳过。 |
| **中 / 磁盘残留** | [`lib/data/services/model_manager.dart`](../lib/data/services/model_manager.dart) | `importModel` 复制或流写入 GB 级模型 `.part` 临时文件时，若中途出错未清理残留文件。 | 为复制、校验到重命名全链路包裹 `try / catch`，异常时删除 `.part` 临时文件后再抛出。 |
| **中 / 原生句柄泄露** | [`lib/features/reader/chapter_paginator.dart`](../../lib/features/reader/chapter_paginator.dart)、[`lib/domain/reader/reading_locator.dart`](../lib/domain/reader/reading_locator.dart)、[`lib/domain/reader/forced_hyphenation.dart`](../lib/domain/reader/forced_hyphenation.dart) | 分页、滚动/翻页定位与强制连字符测算共 10 处高频创建 `TextPainter` 后未调用 `.dispose()`，长书反复重排会累积未释放的原生段落对象。 | 全部改用 `try { ... } finally { painter.dispose(); }` 确保即时释放。 |
| **低中 / 查询转义** | [`lib/data/services/dictionary_service.dart`](../lib/data/services/dictionary_service.dart) | `suggest` 与 `_queryInflected` 的 `LIKE` 查询未对 `%` / `_` / `\` 转义，含通配符输入会产生模糊误匹配。 | 新增 `_escapeLike` 辅助函数并附加 `ESCAPE '\'`。 |

---

## 三、验证与提交
- 新增专项回归测试 [`test/security_and_stability_audit_test.dart`](../test/security_and_stability_audit_test.dart)：覆盖含单引号/通配符词条删书、恶意超大列号 XLSX 防护及 `TranslationService` 真实字节数 `modelId` 持久化。
- `dart analyze`：`No issues found!`（0 问题）
- `flutter test --reporter compact`：**190 / 190 全部通过**。
