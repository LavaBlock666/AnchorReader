import 'dart:convert';

import 'package:anchor_reader/domain/translation/prompt_template.dart';
import 'package:anchor_reader/domain/translation/translation_preference.dart';

String buildPlaygroundHtml() {
  final defaultTemplateJson = jsonEncode(defaultPromptTemplate);
  final builtinPrefsJson = jsonEncode(builtInTranslationPreferencePresets);
  return '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>AnchorReader 本地推理调试工作台</title>
<style>
  :root {
    --bg: #f4f6f9;
    --card: #ffffff;
    --border: #d8dee6;
    --text: #1c2430;
    --muted: #5f6c7b;
    --brand: #265985;
    --brand-soft: #e6eff7;
    --ok: #1f7a4c;
    --warn: #b45309;
    --err: #b42318;
    --code-bg: #f1f4f8;
    --mono: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
  }
  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #12161c;
      --card: #1a2029;
      --border: #2c3542;
      --text: #e6ecf2;
      --muted: #98a4b3;
      --brand: #5b9bd5;
      --brand-soft: #1f3145;
      --code-bg: #141921;
    }
  }
  * { box-sizing: border-box; }
  body {
    margin: 0;
    font: 13px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", "Microsoft YaHei", sans-serif;
    background: var(--bg);
    color: var(--text);
  }
  header {
    position: sticky;
    top: 0;
    z-index: 20;
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
    padding: 10px 16px;
    background: var(--card);
    border-bottom: 1px solid var(--border);
  }
  header h1 { font-size: 15px; margin: 0 8px 0 0; white-space: nowrap; }
  .badge {
    display: inline-flex;
    align-items: center;
    gap: 4px;
    padding: 3px 8px;
    border-radius: 999px;
    font-size: 12px;
    border: 1px solid var(--border);
    background: var(--code-bg);
  }
  .badge.ok { color: var(--ok); border-color: var(--ok); }
  .badge.warn { color: var(--warn); border-color: var(--warn); }
  .badge.err { color: var(--err); border-color: var(--err); }
  .spacer { flex: 1; }
  main {
    display: grid;
    grid-template-columns: minmax(340px, 460px) minmax(420px, 1fr);
    gap: 12px;
    padding: 12px 16px 32px;
    align-items: start;
  }
  @media (max-width: 980px) {
    main { grid-template-columns: 1fr; }
  }
  .col { display: flex; flex-direction: column; gap: 10px; }
  .tabs {
    display: flex;
    gap: 6px;
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 8px;
    padding: 5px;
  }
  .tab-btn {
    flex: 1;
    justify-content: center;
    padding: 7px 12px;
    border: 1px solid transparent;
    border-radius: 6px;
    background: transparent;
    color: var(--muted);
    font-weight: 600;
    cursor: pointer;
  }
  .tab-btn.active {
    background: var(--brand);
    color: #fff;
    border-color: var(--brand);
  }
  .slice-card {
    border: 1px solid var(--border);
    border-radius: 6px;
    padding: 7px 9px;
    background: var(--code-bg);
    display: flex;
    flex-direction: column;
    gap: 3px;
  }
  .cmp-active { background: var(--brand-soft); }
  details.card, section.card {
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 8px;
    overflow: hidden;
  }
  details.card > summary, .card-head {
    display: flex;
    align-items: center;
    justify-content: space-between;
    padding: 9px 12px;
    font-weight: 600;
    cursor: pointer;
    user-select: none;
    background: var(--card);
    border-bottom: 1px solid transparent;
  }
  details.card[open] > summary, .card-head { border-bottom-color: var(--border); }
  .card-body { padding: 10px 12px; display: flex; flex-direction: column; gap: 8px; }
  .grid2 { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .grid3 { display: grid; grid-template-columns: 1fr 1fr 1fr; gap: 8px; }
  label.field { display: flex; flex-direction: column; gap: 3px; font-size: 12px; color: var(--muted); }
  label.check { display: inline-flex; align-items: center; gap: 6px; font-size: 12px; cursor: pointer; }
  input[type="text"], input[type="number"], select, textarea {
    width: 100%;
    padding: 6px 8px;
    border: 1px solid var(--border);
    border-radius: 6px;
    background: var(--bg);
    color: var(--text);
    font: inherit;
  }
  textarea { font-family: var(--mono); font-size: 12px; resize: vertical; min-height: 70px; }
  button {
    padding: 6px 10px;
    border: 1px solid var(--border);
    border-radius: 6px;
    background: var(--card);
    color: var(--text);
    font: inherit;
    font-size: 12px;
    cursor: pointer;
    white-space: nowrap;
  }
  button:hover { background: var(--brand-soft); border-color: var(--brand); }
  button.primary { background: var(--brand); color: #fff; border-color: var(--brand); }
  button.primary:hover { opacity: 0.92; }
  button.danger:hover { border-color: var(--err); color: var(--err); }
  button:disabled { opacity: 0.5; cursor: not-allowed; }
  .row { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }
  .chips { display: flex; flex-wrap: wrap; gap: 4px; }
  .chip {
    padding: 2px 7px;
    font-size: 11px;
    border: 1px solid var(--border);
    border-radius: 999px;
    cursor: pointer;
    background: var(--code-bg);
  }
  .chip:hover { border-color: var(--brand); color: var(--brand); }
  table { width: 100%; border-collapse: collapse; font-size: 12px; }
  th, td { border: 1px solid var(--border); padding: 4px 5px; vertical-align: top; }
  th { background: var(--code-bg); text-align: left; font-weight: 600; }
  .case-item {
    border: 1px solid var(--border);
    border-radius: 6px;
    padding: 8px;
    background: var(--bg);
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .case-item.active { border-color: var(--brand); box-shadow: 0 0 0 1px var(--brand); }
  pre.box {
    margin: 0;
    padding: 8px 10px;
    border-radius: 6px;
    background: var(--code-bg);
    border: 1px solid var(--border);
    font: 12px/1.5 var(--mono);
    white-space: pre-wrap;
    word-break: break-word;
    max-height: 360px;
    overflow: auto;
  }
  .result-card {
    border: 1px solid var(--border);
    border-radius: 6px;
    padding: 10px;
    background: var(--bg);
    display: flex;
    flex-direction: column;
    gap: 6px;
  }
  .ab-grid { display: grid; grid-template-columns: 1fr 1fr; gap: 8px; }
  .muted { color: var(--muted); font-size: 12px; }
  .out-text { font-size: 14px; line-height: 1.6; padding: 6px 8px; background: var(--card); border-radius: 6px; border: 1px solid var(--border); }
  .modal-backdrop {
    position: fixed;
    inset: 0;
    background: rgba(0, 0, 0, 0.45);
    display: none;
    align-items: center;
    justify-content: center;
    z-index: 50;
  }
  .modal-backdrop.open { display: flex; }
  .modal {
    width: min(680px, 94vw);
    background: var(--card);
    border: 1px solid var(--border);
    border-radius: 10px;
    padding: 14px;
    display: flex;
    flex-direction: column;
    gap: 10px;
  }
  #toast {
    position: fixed;
    right: 16px;
    bottom: 16px;
    background: #1c2430;
    color: #fff;
    padding: 8px 12px;
    border-radius: 6px;
    font-size: 12px;
    display: none;
    z-index: 60;
  }
</style>
</head>
<body>
<header>
  <h1>AnchorReader 推理工作台</h1>
  <select id="modelSelect" style="max-width:260px"></select>
  <span id="statusBadge" class="badge">未加载</span>
  <select id="presetSelect" style="max-width:250px">
    <option value="">-- 载入合成预设 --</option>
  </select>
  <button id="btnLoadPreset">载入预设</button>
  <span class="spacer"></span>
  <button id="btnImportXlsx">导入 XLSX 术语库</button>
  <button id="btnImportDebug">导入 App 调试 JSON</button>
  <button id="btnExportApp">导出 App 配置 JSON</button>
  <button id="btnSaveLocal">存到本地目录</button>
  <button id="btnLoadLocal">读本地文件</button>
  <button id="btnUnload" class="danger">卸载模型</button>
</header>

<main>
  <!-- Left Column: Engine / Sampling / Prompt / Knowledge -->
  <div class="col">
    <details class="card" open>
      <summary><span>引擎配置 (ModelRuntimeConfig)</span><span class="muted">与 App 同源</span></summary>
      <div class="card-body">
        <div class="grid3">
          <label class="field">档位
            <select id="rtPreset">
              <option value="power_saver">power_saver (低温省电)</option>
              <option value="balanced">balanced (均衡)</option>
              <option value="performance">performance (性能优先)</option>
              <option value="custom">custom (自定义)</option>
            </select>
          </label>
          <label class="field">contextSize
            <select id="rtCtx">
              <option value="1024">1024</option>
              <option value="2048">2048</option>
              <option value="3072">3072</option>
              <option value="4096">4096</option>
            </select>
          </label>
          <label class="field">threads (2–8)
            <input id="rtThreads" type="number" min="2" max="8" value="4" />
          </label>
        </div>
        <div class="grid2">
          <label class="field">batchSize
            <select id="rtBatch">
              <option value="64">64</option>
              <option value="128">128</option>
              <option value="192">192</option>
              <option value="256">256</option>
              <option value="512">512</option>
            </select>
          </label>
          <label class="field">cooldownMs
            <input id="rtCooldown" type="number" min="0" max="1000" value="0" />
          </label>
        </div>
        <div class="row">
          <label class="check"><input id="rtFA" type="checkbox" checked /> FlashAttention</label>
          <label class="check"><input id="rtKV" type="checkbox" checked /> KV Q8_0 量化</label>
          <label class="check"><input id="rtGpu" type="checkbox" /> 尝试 Vulkan GPU（失败自动回退 CPU）</label>
        </div>
      </div>
    </details>

    <details class="card" open>
      <summary><span>采样参数</span><span class="muted">temp / topP / topK / penalty</span></summary>
      <div class="card-body">
        <div class="grid3">
          <label class="field">temp
            <input id="spTemp" type="number" step="0.1" min="0" max="2" value="0.0" />
          </label>
          <label class="field">topP
            <input id="spTopP" type="number" step="0.05" min="0.05" max="1" value="0.6" />
          </label>
          <label class="field">topK
            <input id="spTopK" type="number" step="1" min="1" max="200" value="20" />
          </label>
        </div>
        <div class="grid2">
          <label class="field">penalty
            <input id="spPenalty" type="number" step="0.01" min="0.8" max="2" value="1.05" />
          </label>
          <label class="field">maxTokens
            <input id="spMaxTokens" type="number" step="64" min="32" max="4096" value="1024" />
          </label>
        </div>
        <label class="field">stopSequences（逗号分隔）
          <input id="spStops" type="text" value="&lt;｜hy_place▁holder▁no▁2｜&gt;" />
        </label>
        <label class="check"><input id="spRetry" type="checkbox" checked /> 异常非中文字符低温重译</label>
      </div>
    </details>

    <details class="card" open>
      <summary><span>提示词与策略 (TranslationOptionsConfig)</span></summary>
      <div class="card-body">
        <div class="grid2">
          <label class="field">翻译风格
            <select id="optStyle">
              <option value="literary">literary（默认文学）</option>
              <option value="literal">literal（偏直译）</option>
              <option value="colloquial">colloquial（自然口语）</option>
              <option value="formal">formal（严谨书面）</option>
            </select>
          </label>
          <label class="field">maxTermsPerSentence
            <input id="optMaxTerms" type="number" min="5" max="30" value="12" />
          </label>
        </div>
        <div class="grid3">
          <label class="field">滑动上下文
            <select id="optCtxMode">
              <option value="source_only">仅原文</option>
              <option value="off">关闭</option>
            </select>
          </label>
          <label class="field">前文句数
            <input id="optCtxSentences" type="number" min="1" max="8" value="2" />
          </label>
          <label class="field">前文字符上限
            <input id="optCtxMaxChars" type="number" min="80" max="2000" step="50" value="400" />
          </label>
        </div>
        <div class="grid2">
          <label class="field">后文前瞻（Lookahead）实验
            <select id="lookaheadMode">
              <option value="off">关闭</option>
              <option value="fallback_when_no_prev">仅无前文（章首）时注入</option>
              <option value="always">始终注入</option>
            </select>
          </label>
          <label class="field">后文提示头
            <input id="lookaheadHeader" type="text" value="后文参考（仅作语境参考，切勿翻译）：" />
          </label>
        </div>
        <div class="row">
          <label class="check"><input id="optAttrs" type="checkbox" checked /> 注入术语属性</label>
          <label class="check"><input id="optNotes" type="checkbox" /> 注入术语备注</label>
          <label class="check"><input id="rawPromptMode" type="checkbox" /> Raw Prompt 直发</label>
        </div>
        <label class="field">
          <span class="row" style="justify-content:space-between">
            <span>自定义 Prompt 模板（留空使用 App 默认拼装）</span>
            <span class="row">
              <button type="button" id="btnFillTemplate">填入默认模板</button>
              <button type="button" id="btnClearTemplate">清空</button>
            </span>
          </span>
          <textarea id="optTemplate" rows="6" placeholder="可用占位符：{{worldbook}} {{context}} {{glossary}} {{guidance}} {{source}} {{tasks}} {{preferences}} {{style}}"></textarea>
        </label>
        <label class="field" id="rawPromptWrap" style="display:none">Raw Prompt 内容
          <textarea id="rawPromptText" rows="7"></textarea>
        </label>
      </div>
    </details>

    <details class="card">
      <summary><span>世界书 &amp; 翻译偏好</span></summary>
      <div class="card-body">
        <label class="field">世界书（≤ 1000 字符）
          <textarea id="worldbook" rows="3"></textarea>
        </label>
        <div class="muted">快速加入内置偏好：</div>
        <div class="chips" id="prefChips"></div>
        <label class="field">当前生效偏好（每行一条）
          <textarea id="preferences" rows="4"></textarea>
        </label>
        <div class="muted" style="margin-top:6px">译文后处理替换（无损即时生效，每行格式：<code>原词 =&gt; 替换词</code>）</div>
        <label class="field">原文排除词（选填，用 | 或逗号分隔，命中整句跳过替换）
          <input id="postReplaceExcludes" type="text" placeholder="例如：human|man|woman" />
        </label>
        <label class="field">替换规则（支持 <code>|</code> 合并多词，如：<code>其他人|别人 =&gt; 其他同伴</code>）
          <textarea id="postReplaceRules" rows="4" placeholder="其他人|别人 =&gt; 其他同伴&#10;每个人 =&gt; 每个成员"></textarea>
        </label>
      </div>
    </details>

    <details class="card">
      <summary><span>全局术语表 (固定译名 / 译法建议)</span><span id="glossarySummaryBadge" class="muted">0 条</span></summary>
      <div class="card-body">
        <div class="row">
          <button type="button" id="btnAddGlossary">+ 新增术语</button>
          <button type="button" id="btnImportXlsxCard">导入 XLSX</button>
          <label class="check"><input id="xlsxMergeMode" type="checkbox" /> 合并到现有术语</label>
          <label class="check"><input id="xlsxApplyExtras" type="checkbox" checked /> 同步表2世界书/偏好</label>
        </div>
        <div class="row">
          <input id="glossarySearch" type="text" placeholder="筛选原文 / 译名 / 别名 / 变体 / 类型 / 分组…" style="flex:1;min-width:160px" />
          <label class="check"><input id="glossaryShowAll" type="checkbox" /> 展开全部</label>
        </div>
        <div id="glossaryStats" class="muted" style="font-size:11px">样例若自带 glossaryOverride，会优先用样例自己的术语</div>
        <div style="overflow:auto;max-height:420px">
          <table style="min-width:980px">
            <thead>
              <tr>
                <th>启用</th><th>原文</th><th>译名/建议</th><th>模式</th><th>类型</th>
                <th>英文别名(|)</th><th>错误变体(|)</th><th>大小写</th><th>分组</th><th>范围</th>
                <th>属性 JSON</th><th>备注</th><th></th>
              </tr>
            </thead>
            <tbody id="glossaryBody"></tbody>
          </table>
        </div>
      </div>
    </details>
  </div>

  <!-- Right Column: 2 Tabs (翻译测试 / 拆句测试) -->
  <div class="col">
    <div class="tabs" role="tablist">
      <button type="button" id="tabBtnTranslate" class="tab-btn active" role="tab">翻译测试</button>
      <button type="button" id="tabBtnSplit" class="tab-btn" role="tab">拆句测试</button>
    </div>

    <div id="paneTranslate" class="col">
    <section class="card">
      <div class="card-head">
        <span>测试样例 (<span id="caseCount">0</span>)</span>
        <div class="row">
          <button type="button" id="btnAddCase">+ 新增样例</button>
          <button type="button" id="btnImportNotes">导入阅读笔记</button>
          <button type="button" id="btnDupCase">复制当前</button>
          <button type="button" id="btnDelCase" class="danger">删除当前</button>
        </div>
      </div>
      <div class="card-body">
        <div id="caseList" style="display:flex;flex-direction:column;gap:6px;max-height:280px;overflow:auto"></div>
        <div class="grid2" style="margin-top:4px">
          <label class="field">当前样例标题
            <input id="caseLabel" type="text" />
          </label>
          <div class="row" style="padding-top:16px">
            <label class="check"><input id="caseItalic" type="checkbox" /> 含 「」 斜体</label>
            <label class="check"><input id="caseBold" type="checkbox" /> 含 『』 粗体</label>
            <label class="check"><input id="caseInvertItalic" type="checkbox" /> 反相斜体</label>
          </div>
        </div>
        <div style="border:1px solid var(--border);border-radius:6px;padding:7px 9px;background:var(--code-bg);display:flex;flex-direction:column;gap:5px">
          <div class="row">
            <label class="check"><input id="imEnabled" type="checkbox" checked /> 输入标注自动转 「」/『』</label>
            <select id="imPreset" style="width:auto;min-width:130px;padding:3px 6px">
              <option value="md">Markdown (* / **)</option>
              <option value="html">HTML (&lt;i&gt; / &lt;b&gt;)</option>
              <option value="bracket">方括号 ([i] / [b])</option>
              <option value="tilde_hash">波浪/井号 (~ / #)</option>
              <option value="custom">自定义</option>
            </select>
            <label class="row muted" style="gap:3px">斜体<input id="imItalicOpen" type="text" style="width:46px;padding:3px 5px" value="*" />/<input id="imItalicClose" type="text" style="width:46px;padding:3px 5px" value="*" /></label>
            <label class="row muted" style="gap:3px">粗体<input id="imBoldOpen" type="text" style="width:46px;padding:3px 5px" value="**" />/<input id="imBoldClose" type="text" style="width:46px;padding:3px 5px" value="**" /></label>
          </div>
          <div id="imHint" class="muted" style="font-size:11px"></div>
        </div>
        <label class="field">待译原文 (source)
          <textarea id="caseSource" rows="3"></textarea>
        </label>
        <label class="field">预期译文（选填，用于结果对照与分析）
          <textarea id="caseExpected" rows="2" placeholder="输入你期望的中文译文…"></textarea>
        </label>
        <label class="field">问题批注（选填）
          <input id="caseNote" type="text" placeholder="如：代词翻成人、多义词误译、漏译等" />
        </label>
        <label class="field">样例前文参考（每行一句，留空则用上方全局）
          <textarea id="caseContext" rows="2"></textarea>
        </label>
        <label class="field">后文参考 nextContext（选填，配合上方 Lookahead 实验）
          <textarea id="caseNextContext" rows="2" placeholder="可选：填入下一句或下一段原文"></textarea>
        </label>
        <div class="row">
          <button type="button" id="btnPreview">预览完整 Prompt</button>
          <button type="button" id="btnRunOne" class="primary">运行当前样例</button>
          <button type="button" id="btnRunAll" class="primary">运行全部样例</button>
          <button type="button" id="btnSaveBaseline">存为对照基线 A</button>
          <button type="button" id="btnClearBaseline">清空基线 A</button>
          <span id="runHint" class="muted"></span>
        </div>
      </div>
    </section>

    <section class="card">
      <div class="card-head">
        <span>Prompt 实时预览</span>
        <span id="previewMeta" class="muted"></span>
      </div>
      <div class="card-body">
        <pre id="previewBox" class="box">点击「预览完整 Prompt」或运行样例查看实际发给模型的 Prompt。</pre>
      </div>
    </section>

    <section class="card">
      <div class="card-head">
        <span>推理结果 &amp; A/B 对比</span>
        <div class="row">
          <span id="resultSummary" class="muted"></span>
          <button type="button" id="btnSaveResults">保存对比结果到本地</button>
        </div>
      </div>
      <div class="card-body" id="resultsArea">
        <div class="muted">暂无结果。</div>
      </div>
    </section>
    </div>

    <div id="paneSplit" class="col" style="display:none">
      <section class="card">
        <div class="card-head">
          <span>拆句策略配置</span>
          <span class="muted">无模型毫秒级预览；可对比多组策略</span>
        </div>
        <div class="card-body">
          <div class="grid2">
            <label class="field">拆句模式
              <select id="splitMode">
                <option value="app_current">现行规则（安全上限6+目标180 DP）</option>
                <option value="term_capped">自定义术语上限（DP 弹性合并）</option>
                <option value="no_isolation">关闭术语上限（按字长 DP 合并）</option>
                <option value="fine">细粒度逐句</option>
                <option value="long_chunk">长块合并</option>
                <option value="off">整段不拆</option>
              </select>
            </label>
            <div class="row" style="padding-top:16px;flex-wrap:wrap">
              <button type="button" class="chip" data-split-preset="app_current:180:320:6">现行 6/180</button>
              <button type="button" class="chip" data-split-preset="term_capped:280:360:6">上限6/280</button>
              <button type="button" class="chip" data-split-preset="term_capped:180:320:4">上限4/180</button>
              <button type="button" class="chip" data-split-preset="no_isolation:180:320:0">无上限 180</button>
              <button type="button" class="chip" data-split-preset="no_isolation:350:420:0">无上限 350</button>
              <button type="button" class="chip" data-split-preset="fine:8:320:0">细粒度</button>
              <button type="button" class="chip" data-split-preset="off:180:320:0">整段不拆</button>
            </div>
          </div>
          <div class="grid2" style="grid-template-columns:repeat(4,minmax(0,1fr))">
            <label class="field">目标合并字长
              <input id="splitTargetChars" type="number" min="60" max="2000" step="20" value="180" />
            </label>
            <label class="field">单组字长上限
              <input id="splitMaxChars" type="number" min="120" max="4000" step="40" value="320" />
            </label>
            <label class="field">单块安全术语上限
              <input id="splitMaxTerms" type="number" min="0" max="30" step="1" value="6" />
            </label>
            <label class="field">极短碎片吸收阈值
              <input id="splitMinFragmentChars" type="number" min="0" max="60" step="1" value="8" />
            </label>
          </div>
        </div>
      </section>

      <section class="card">
        <div class="card-head">
          <span>拆句测试样例 (<span id="splitCaseCount">0</span>)</span>
          <div class="row">
            <button type="button" id="btnAddSplitCase">+ 新增段落</button>
            <button type="button" id="btnImportNotesSplit">导入阅读笔记</button>
            <button type="button" id="btnDupSplitCase">复制当前</button>
            <button type="button" id="btnDelSplitCase" class="danger">删除当前</button>
          </div>
        </div>
        <div class="card-body">
          <div id="splitCaseList" style="display:flex;flex-direction:column;gap:6px;max-height:220px;overflow:auto"></div>
          <label class="field">当前段落标题
            <input id="splitCaseLabel" type="text" />
          </label>
          <label class="field">待拆段落原文（独立于「翻译测试」样例）
            <textarea id="splitCaseSource" rows="5" placeholder="粘贴需要测试拆句与合并策略的完整段落…"></textarea>
          </label>
          <label class="field">问题批注（选填）
            <input id="splitCaseNote" type="text" placeholder="如：双替换句切分、对话引号误拆、跨句语境不足等" />
          </label>
          <div class="row">
            <button type="button" id="btnSplitPreview" class="primary">立即预览拆句对比</button>
            <button type="button" id="btnSplitRunModel">用当前拆句策略实跑翻译</button>
            <span id="splitRunHint" class="muted"></span>
          </div>
        </div>
      </section>

      <section class="card">
        <div class="card-head">
          <span>切片预览 &amp; 多策略并排对比</span>
          <span id="splitPreviewMeta" class="muted"></span>
        </div>
        <div class="card-body" style="gap:10px">
          <div id="splitActiveSlices" style="display:flex;flex-direction:column;gap:6px">
            <div class="muted">点击「立即预览拆句对比」查看当前策略切片与全部策略对照表。</div>
          </div>
          <div style="overflow:auto">
            <table>
              <thead>
                <tr>
                  <th style="width:120px">策略</th>
                  <th style="width:52px">组数</th>
                  <th style="width:68px">最长组</th>
                  <th style="width:68px">最短组</th>
                  <th>切片长度分布与摘要</th>
                </tr>
              </thead>
              <tbody id="splitCompareBody"></tbody>
            </table>
          </div>
          <div id="splitModelResult" style="display:none"></div>
        </div>
      </section>
    </div>
  </div>
</main>

<!-- Modal -->
<div id="modalBackdrop" class="modal-backdrop">
  <div class="modal">
    <div class="row" style="justify-content:space-between">
      <strong id="modalTitle">导入 / 导出</strong>
      <button type="button" id="btnCloseModal">关闭</button>
    </div>
    <div id="modalHint" class="muted"></div>
    <textarea id="modalText" rows="12"></textarea>
    <div class="row" style="justify-content:flex-end">
      <button type="button" id="btnModalCopy">复制内容</button>
      <button type="button" id="btnModalConfirm" class="primary">确认导入</button>
    </div>
  </div>
</div>

<input id="xlsxFileInput" type="file" accept=".xlsx" style="display:none" />
<div id="toast"></div>

<script>
const DEFAULT_TEMPLATE = $defaultTemplateJson;
const BUILTIN_PREFS = $builtinPrefsJson;
const STORAGE_KEY = 'anchor_playground_state_v1';

let state = {
  modelPath: 'models/Hy-MT3-1.8B-Q8_0.gguf',
  runtimeConfig: {
    preset: 'balanced', threads: 4, contextSize: 2048, batchSize: 256,
    cooldownMs: 0, flashAttention: true, kvCacheQuantized: true,
    experimentalVulkanGpu: false, thermalProtection: true,
    loadPolicy: 'on_demand', unloadPolicy: 'idle_3min'
  },
  translationOptions: {
    sentenceSplitEnabled: true, sentenceMergeMode: 'balanced',
    sentenceInterleaveDisplay: false, retranslateSingleSentence: false,
    maxTermsPerSentence: 12, injectTermAttributes: false, injectTermNotes: false,
    preserveInlineFormatTags: true, slidingContextMode: 'source_only',
    slidingContextEnabled: true, slidingContextSentences: 2,
    translationStyleId: 'literary', temperature: 0.0,
    customPromptTemplate: '', modelPromptTemplates: {}
  },
  sampling: {
    temp: 0.0, topP: 0.6, topK: 20, penalty: 1.05, maxTokens: 1024,
    stopSequences: ['<｜hy_place▁holder▁no▁2｜>'], foreignScriptRetry: true
  },
  worldbook: '',
  preferences: [],
  postReplace: { collection: { rules: [], excludeSourceWords: [] }, book: { rules: [], excludeSourceWords: [] } },
  contextEntries: [],
  glossary: [],
  rawPromptMode: false,
  rawPromptText: '',
  contextMaxChars: 800,
  splitConfig: { mode: 'app_current', targetMergeChars: 180, maxSentenceChars: 320, minFragmentChars: 8, maxTermsPerChunk: 6 },
  lookaheadConfig: { mode: 'off', header: '后文参考（仅作语境参考，切勿翻译）：', maxChars: 320 },
  inputMarkup: {
    enabled: true,
    italicOpen: '*', italicClose: '*',
    boldOpen: '**', boldClose: '**'
  },
  cases: [{
    id: 'c1', label: '示例 1',
    source: 'She glanced across the frozen creek and wondered whether they would wait until dawn.',
    contextEntries: [], expectItalic: false, expectBold: false
  }],
  splitCases: [{
    id: 's1', label: '拆句示例 1',
    source: 'Alden checked the lantern by the gate. Rain drummed softly against the stone wall. He paused and listened to the wind passing through the empty yard. Somewhere beyond the hedge, a branch snapped. They decided to wait until dawn.',
    reviewNote: '', contextEntries: [], expectItalic: false, expectBold: false
  }]
};

let activeCaseIdx = 0;
let activeSplitCaseIdx = 0;
let activeRightTab = 'translate';
let lastResults = [];
let resultsById = {};
let baselineById = {};
let modalMode = '';

const el = id => document.getElementById(id);
const toast = msg => {
  const t = el('toast');
  t.textContent = msg;
  t.style.display = 'block';
  clearTimeout(toast._tid);
  toast._tid = setTimeout(() => t.style.display = 'none', 2600);
};

function esc(s) {
  return String(s ?? '').replace(/[&<>"']/g, m => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
}

async function api(path, body) {
  const res = await fetch(path, body === undefined ? undefined : {
    method: 'POST',
    headers: {'Content-Type': 'application/json'},
    body: JSON.stringify(body)
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || ('HTTP ' + res.status));
  return data;
}

function updateStatusBadge(st) {
  const b = el('statusBadge');
  b.className = 'badge';
  if (st.state === 'loaded') {
    b.classList.add('ok');
    b.textContent = '已加载 · ' + (st.backendLabel || '');
  } else if (st.state === 'loading') {
    b.classList.add('warn');
    b.textContent = '加载中…';
  } else if (st.state === 'error') {
    b.classList.add('err');
    b.textContent = '加载失败';
    b.title = st.lastError || '';
  } else {
    b.textContent = '未加载';
  }
}

function collectFromUi() {
  state.modelPath = el('modelSelect').value || state.modelPath;
  state.runtimeConfig = {
    ...state.runtimeConfig,
    preset: el('rtPreset').value,
    contextSize: Number(el('rtCtx').value) || 2048,
    threads: Number(el('rtThreads').value) || 4,
    batchSize: Number(el('rtBatch').value) || 256,
    cooldownMs: Number(el('rtCooldown').value) || 0,
    flashAttention: el('rtFA').checked || el('rtKV').checked,
    kvCacheQuantized: el('rtKV').checked,
    experimentalVulkanGpu: el('rtGpu').checked,
  };
  state.sampling = {
    temp: Number(el('spTemp').value) || 0,
    topP: Number(el('spTopP').value) || 0.6,
    topK: Number(el('spTopK').value) || 20,
    penalty: Number(el('spPenalty').value) || 1.05,
    maxTokens: Number(el('spMaxTokens').value) || 1024,
    stopSequences: el('spStops').value.split(',').map(s => s.trim()).filter(Boolean),
    foreignScriptRetry: el('spRetry').checked,
  };
  const tpl = el('optTemplate').value;
  const modelKey = state.modelPath.split('/').pop() || 'Hy-MT3-1.8B-Q8_0.gguf';
  const map = {...(state.translationOptions.modelPromptTemplates || {})};
  if (tpl.trim()) map[modelKey] = tpl; else delete map[modelKey];
  state.translationOptions = {
    ...state.translationOptions,
    translationStyleId: el('optStyle').value,
    maxTermsPerSentence: Number(el('optMaxTerms').value) || 12,
    slidingContextMode: el('optCtxMode').value,
    slidingContextEnabled: el('optCtxMode').value !== 'off',
    slidingContextSentences: Number(el('optCtxSentences').value) || 2,
    injectTermAttributes: el('optAttrs').checked,
    injectTermNotes: el('optNotes').checked,
    temperature: state.sampling.temp,
    customPromptTemplate: tpl,
    modelPromptTemplates: map,
  };
  state.contextMaxChars = Number(el('optCtxMaxChars').value) || 800;
  state.splitConfig = {
    mode: el('splitMode').value || 'app_current',
    targetMergeChars: Number(el('splitTargetChars').value) || 180,
    maxSentenceChars: Number(el('splitMaxChars').value) || 320,
    minFragmentChars: Number(el('splitMinFragmentChars').value) || 0,
    maxTermsPerChunk: el('splitMaxTerms').value === '' ? 6 : Number(el('splitMaxTerms').value),
  };
  state.lookaheadConfig = {
    mode: el('lookaheadMode').value || 'off',
    header: el('lookaheadHeader').value.trim() || '后文参考（仅作语境参考，切勿翻译）：',
    maxChars: (state.lookaheadConfig && state.lookaheadConfig.maxChars) || 320,
  };
  state.inputMarkup = {
    enabled: el('imEnabled').checked,
    italicOpen: el('imItalicOpen').value,
    italicClose: el('imItalicClose').value,
    boldOpen: el('imBoldOpen').value,
    boldClose: el('imBoldClose').value,
  };
  state.rawPromptMode = el('rawPromptMode').checked;
  state.rawPromptText = el('rawPromptText').value;
  state.worldbook = el('worldbook').value;
  state.preferences = el('preferences').value.split('\\n').map(s => s.trim()).filter(Boolean);
  const prExcludes = el('postReplaceExcludes').value.split(/[|｜,，;\\n]/).map(s => s.trim()).filter(Boolean);
  const prRules = el('postReplaceRules').value.split('\\n').map((line, i) => {
    const clean = line.trim();
    if (!clean) return null;
    for (const sep of ['=>', '->', '→']) {
      const idx = clean.indexOf(sep);
      if (idx > 0) {
        const from = clean.slice(0, idx).trim();
        const to = clean.slice(idx + sep.length).trim();
        if (from) return { id: 'pg_pr_' + i, from, to, enabled: true, scope: 'book', updatedAt: 0 };
      }
    }
    return null;
  }).filter(Boolean);
  state.postReplace = {
    collection: (state.postReplace && state.postReplace.collection) || { rules: [], excludeSourceWords: [] },
    book: { rules: prRules, excludeSourceWords: prExcludes },
  };
  syncActiveCaseFromEditor();
  syncActiveSplitCaseFromEditor();
  try { localStorage.setItem(STORAGE_KEY, JSON.stringify(state)); } catch (_) {}
}

function syncActiveSplitCaseFromEditor() {
  if (!state.splitCases || !state.splitCases.length) return;
  const c = state.splitCases[activeSplitCaseIdx];
  if (!c) return;
  c.label = el('splitCaseLabel').value;
  c.source = el('splitCaseSource').value;
  c.reviewNote = el('splitCaseNote').value;
}

function switchRightTab(tab) {
  activeRightTab = tab === 'split' ? 'split' : 'translate';
  el('tabBtnTranslate').classList.toggle('active', activeRightTab === 'translate');
  el('tabBtnSplit').classList.toggle('active', activeRightTab === 'split');
  el('paneTranslate').style.display = activeRightTab === 'translate' ? 'flex' : 'none';
  el('paneSplit').style.display = activeRightTab === 'split' ? 'flex' : 'none';
  if (activeRightTab === 'split') {
    runSplitPreview();
  }
}

function ensureSplitCases() {
  if (!Array.isArray(state.splitCases) || !state.splitCases.length) {
    state.splitCases = [{
      id: 's1', label: '拆句示例 1',
      source: 'Alden checked the lantern by the gate. Rain drummed softly against the stone wall. He paused and listened to the wind passing through the empty yard. Somewhere beyond the hedge, a branch snapped. They decided to wait until dawn.',
      reviewNote: '', contextEntries: [], expectItalic: false, expectBold: false
    }];
  }
}

function renderSplitCases() {
  ensureSplitCases();
  el('splitCaseCount').textContent = String(state.splitCases.length);
  const list = el('splitCaseList');
  list.innerHTML = '';
  if (activeSplitCaseIdx >= state.splitCases.length) activeSplitCaseIdx = Math.max(0, state.splitCases.length - 1);
  state.splitCases.forEach((c, idx) => {
    const div = document.createElement('div');
    div.className = 'case-item' + (idx === activeSplitCaseIdx ? ' active' : '');
    div.innerHTML = `
      <div class="row" style="justify-content:space-between">
        <strong>\${esc(c.label || c.id)}</strong>
        <span class="muted">\${(c.source || '').length} 字</span>
      </div>
      <div class="muted" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">\${esc(c.source || '')}</div>
    `;
    div.onclick = () => {
      syncActiveSplitCaseFromEditor();
      activeSplitCaseIdx = idx;
      renderSplitCases();
      runSplitPreview();
    };
    list.appendChild(div);
  });
  const c = state.splitCases[activeSplitCaseIdx];
  if (c) {
    el('splitCaseLabel').value = c.label || '';
    el('splitCaseSource').value = c.source || '';
    el('splitCaseNote').value = c.reviewNote || '';
  }
}

async function runSplitPreview() {
  ensureSplitCases();
  collectFromUi();
  const c = state.splitCases[activeSplitCaseIdx];
  if (!c) return;
  try {
    const r = await api('/api/split_preview', { config: state, splitCase: c });
    const active = r.active || { count: 0, maxLen: 0, minLen: 0, slices: [], label: '' };
    el('splitPreviewMeta').textContent = `\${active.label || ''} · \${active.count} 组 · 最长 \${active.maxLen} / 最短 \${active.minLen} 字`;
    const box = el('splitActiveSlices');
    box.innerHTML = '';
    if (!(active.slices || []).length) {
      box.innerHTML = '<div class="muted">原文为空。</div>';
    } else {
      active.slices.forEach(s => {
        const card = document.createElement('div');
        card.className = 'slice-card';
        const termsHtml = (s.fixedTerms || []).length
          ? `<span class="badge warn">固定术语(\${s.distinctFixedTerms ?? s.fixedTerms.length}): \${esc(s.fixedTerms.join(' / '))}</span>`
          : '';
        card.innerHTML = `
          <div class="row" style="justify-content:space-between">
            <strong>切片 #\${s.index}（\${s.length} 字）</strong>
            \${termsHtml}
          </div>
          <div style="font-family:var(--mono);font-size:12px;white-space:pre-wrap">\${esc(s.text)}</div>
        `;
        box.appendChild(card);
      });
    }
    const tbody = el('splitCompareBody');
    tbody.innerHTML = '';
    (r.comparisons || []).forEach(row => {
      const tr = document.createElement('tr');
      const isCurrent = row.mode === (state.splitConfig && state.splitConfig.mode) &&
        (row.mode === 'off' || row.mode === 'fine' || row.mode === 'app_current' ||
          row.targetMergeChars === (state.splitConfig && state.splitConfig.targetMergeChars));
      if (isCurrent) tr.className = 'cmp-active';
      const lens = (row.slices || []).map(s => s.length + '字').join(' + ');
      tr.innerHTML = `
        <td><strong>\${esc(row.label)}</strong></td>
        <td>\${row.count}</td>
        <td>\${row.maxLen}</td>
        <td>\${row.minLen}</td>
        <td style="font-family:var(--mono);font-size:11px">\${esc(lens)}</td>
      `;
      tbody.appendChild(tr);
    });
  } catch (e) {
    toast('拆句预览失败：' + e.message);
  }
}

function syncActiveCaseFromEditor() {
  const c = state.cases[activeCaseIdx];
  if (!c) return;
  c.label = el('caseLabel').value;
  c.source = el('caseSource').value;
  c.expectedOutput = el('caseExpected').value;
  c.reviewNote = el('caseNote').value;
  c.expectItalic = el('caseItalic').checked;
  c.expectBold = el('caseBold').checked;
  c.invertItalic = el('caseInvertItalic').checked;
  c.contextEntries = el('caseContext').value
    .split('\\n')
    .map(s => s.trim())
    .filter(Boolean)
    .map(s => ({source: s}));
  c.nextContext = el('caseNextContext').value;
}

const IM_PRESETS = {
  md: { italicOpen: '*', italicClose: '*', boldOpen: '**', boldClose: '**' },
  html: { italicOpen: '<i>', italicClose: '</i>', boldOpen: '<b>', boldClose: '</b>' },
  bracket: { italicOpen: '[i]', italicClose: '[/i]', boldOpen: '[b]', boldClose: '[/b]' },
  tilde_hash: { italicOpen: '~', italicClose: '~', boldOpen: '#', boldClose: '#' },
};

function detectImPreset(im) {
  for (const [k, v] of Object.entries(IM_PRESETS)) {
    if (im.italicOpen === v.italicOpen && im.italicClose === v.italicClose &&
        im.boldOpen === v.boldOpen && im.boldClose === v.boldClose) return k;
  }
  return 'custom';
}

function updateImHint() {
  const enabled = el('imEnabled').checked;
  const io = el('imItalicOpen').value, ic = el('imItalicClose').value;
  const bo = el('imBoldOpen').value, bc = el('imBoldClose').value;
  el('imHint').textContent = enabled
    ? `送模前自动转换：\${io}really\${ic} → 「really」 · \${bo}StarClan\${bc} → 『StarClan』（亦支持直接输入 「」/『』）`
    : '已关闭自动转换，输入原文将按原样发送（仍识别直接输入的 「」/『』）。';
}

function applyStateToUi() {
  if (state.modelPath && [...el('modelSelect').options].some(o => o.value === state.modelPath)) {
    el('modelSelect').value = state.modelPath;
  }
  el('rtPreset').value = state.runtimeConfig.preset || 'balanced';
  el('rtCtx').value = String(state.runtimeConfig.contextSize || 2048);
  el('rtThreads').value = String(state.runtimeConfig.threads || 4);
  el('rtBatch').value = String(state.runtimeConfig.batchSize || 256);
  el('rtCooldown').value = String(state.runtimeConfig.cooldownMs ?? 0);
  el('rtFA').checked = !!state.runtimeConfig.flashAttention;
  el('rtKV').checked = !!state.runtimeConfig.kvCacheQuantized;
  el('rtGpu').checked = !!state.runtimeConfig.experimentalVulkanGpu;

  el('spTemp').value = String(state.sampling.temp ?? 0);
  el('spTopP').value = String(state.sampling.topP ?? 0.6);
  el('spTopK').value = String(state.sampling.topK ?? 20);
  el('spPenalty').value = String(state.sampling.penalty ?? 1.05);
  el('spMaxTokens').value = String(state.sampling.maxTokens ?? 1024);
  el('spStops').value = (state.sampling.stopSequences || []).join(', ');
  el('spRetry').checked = state.sampling.foreignScriptRetry !== false;

  el('optStyle').value = state.translationOptions.translationStyleId || 'literary';
  el('optMaxTerms').value = String(state.translationOptions.maxTermsPerSentence || 12);
  el('optCtxMode').value = state.translationOptions.slidingContextMode === 'off' ? 'off' : 'source_only';
  el('optCtxSentences').value = String(state.translationOptions.slidingContextSentences || 2);
  el('optCtxMaxChars').value = String(state.contextMaxChars || 800);
  const sc = state.splitConfig || { mode: 'app_current', targetMergeChars: 180, maxSentenceChars: 320, minFragmentChars: 8, maxTermsPerChunk: 6 };
  el('splitMode').value = sc.mode || 'app_current';
  el('splitTargetChars').value = String(sc.targetMergeChars || 180);
  el('splitMaxChars').value = String(sc.maxSentenceChars || 320);
  el('splitMinFragmentChars').value = String(sc.minFragmentChars ?? 8);
  el('splitMaxTerms').value = String(sc.maxTermsPerChunk ?? 6);
  const lc = state.lookaheadConfig || { mode: 'off', header: '后文参考（仅作语境参考，切勿翻译）：', maxChars: 320 };
  el('lookaheadMode').value = lc.mode || 'off';
  el('lookaheadHeader').value = lc.header || '后文参考（仅作语境参考，切勿翻译）：';
  el('optAttrs').checked = state.translationOptions.injectTermAttributes === true;
  el('optNotes').checked = !!state.translationOptions.injectTermNotes;
  el('optTemplate').value = state.translationOptions.customPromptTemplate || '';
  el('rawPromptMode').checked = !!state.rawPromptMode;
  el('rawPromptWrap').style.display = state.rawPromptMode ? 'flex' : 'none';
  el('rawPromptText').value = state.rawPromptText || '';

  el('worldbook').value = state.worldbook || '';
  el('preferences').value = (state.preferences || []).join('\\n');
  const prBook = (state.postReplace && state.postReplace.book) || { rules: [], excludeSourceWords: [] };
  const prCol = (state.postReplace && state.postReplace.collection) || { rules: [], excludeSourceWords: [] };
  el('postReplaceExcludes').value = [...(prCol.excludeSourceWords || []), ...(prBook.excludeSourceWords || [])].join('|');
  el('postReplaceRules').value = [...(prCol.rules || []), ...(prBook.rules || [])].map(r => r.from + ' => ' + (r.to ?? '')).join('\\n');

  const im = state.inputMarkup || { enabled: true, italicOpen: '*', italicClose: '*', boldOpen: '**', boldClose: '**' };
  el('imEnabled').checked = im.enabled !== false;
  el('imItalicOpen').value = im.italicOpen ?? '*';
  el('imItalicClose').value = im.italicClose ?? '*';
  el('imBoldOpen').value = im.boldOpen ?? '**';
  el('imBoldClose').value = im.boldClose ?? '**';
  el('imPreset').value = detectImPreset(im);
  updateImHint();

  renderGlossary();
  renderCases();
  renderSplitCases();
}

const BUILTIN_TYPE_KEY = { '角色名': 'character', '地名': 'location', '组织': 'organization', '专名': 'term' };

function updateGlossaryStats(allList, shownCount, matchedCount) {
  const total = allList.length;
  const active = allList.filter(g => g.active !== false).length;
  const guidance = allList.filter(g => g.mode === 'guidance').length;
  const fixed = total - guidance;
  const aliases = allList.filter(g => (g.sourceAliases || []).length > 0).length;
  const variants = allList.filter(g => (g.variants || []).length > 0).length;
  const attrs = allList.filter(g => g.attributes && Object.keys(g.attributes).length > 0).length;
  const badge = el('glossarySummaryBadge');
  if (badge) badge.textContent = `\${total} 条`;
  const stats = el('glossaryStats');
  if (stats) {
    const capNote = shownCount < matchedCount ? ` · 仅显示前 \${shownCount}/\${matchedCount} 条（勾选“展开全部”查看）` : '';
    stats.textContent = `共 \${total} 条（启用 \${active} · 固定 \${fixed} · 建议 \${guidance} · 别名 \${aliases} · 变体 \${variants} · 属性 \${attrs}）\${capNote}`;
  }
}

function renderGlossary() {
  const tbody = el('glossaryBody');
  tbody.innerHTML = '';
  const all = state.glossary || [];
  const q = (el('glossarySearch')?.value || '').trim().toLowerCase();
  const showAll = !!el('glossaryShowAll')?.checked;
  const matched = [];
  all.forEach((g, idx) => {
    if (!q) { matched.push({ g, idx }); return; }
    const hay = [
      g.source, g.target, g.typeLabel, g.groupName, g.note,
      ...(g.sourceAliases || []), ...(g.variants || []),
    ].join(' ').toLowerCase();
    if (hay.includes(q)) matched.push({ g, idx });
  });
  const limit = showAll ? matched.length : Math.min(matched.length, 50);
  updateGlossaryStats(all, limit, matched.length);

  for (let m = 0; m < limit; m++) {
    const { g, idx } = matched[m];
    const tr = document.createElement('tr');
    const isActive = g.active !== false;
    const isCase = g.caseSensitive === true;
    const scopeVal = (g.scope === 'collection' || g.scope === '本合集') ? 'collection' : 'book';
    tr.style.opacity = isActive ? '1' : '0.55';
    tr.innerHTML = `
      <td style="text-align:center"><input type="checkbox" data-k="active" \${isActive ? 'checked' : ''} /></td>
      <td><input type="text" data-k="source" value="\${esc(g.source)}" style="min-width:105px" /></td>
      <td><input type="text" data-k="target" value="\${esc(g.target)}" style="min-width:110px" /></td>
      <td><select data-k="mode">
        <option value="fixed" \${g.mode !== 'guidance' ? 'selected' : ''}>固定</option>
        <option value="guidance" \${g.mode === 'guidance' ? 'selected' : ''}>建议</option>
      </select></td>
      <td><input type="text" data-k="typeLabel" value="\${esc(g.typeLabel || '专名')}" style="min-width:68px" /></td>
      <td><input type="text" data-k="sourceAliases" value="\${esc((g.sourceAliases || []).join('|'))}" style="min-width:100px" placeholder="a|b" /></td>
      <td><input type="text" data-k="variants" value="\${esc((g.variants || []).join('|'))}" style="min-width:100px" placeholder="错译1|错译2" /></td>
      <td style="text-align:center"><input type="checkbox" data-k="caseSensitive" \${isCase ? 'checked' : ''} /></td>
      <td><input type="text" data-k="groupName" value="\${esc(g.groupName || '')}" style="min-width:72px" /></td>
      <td><select data-k="scope">
        <option value="book" \${scopeVal === 'book' ? 'selected' : ''}>本书</option>
        <option value="collection" \${scopeVal === 'collection' ? 'selected' : ''}>本合集</option>
      </select></td>
      <td><input type="text" data-k="attributes" value="\${esc(JSON.stringify(g.attributes || {}))}" style="min-width:110px" /></td>
      <td><input type="text" data-k="note" value="\${esc(g.note || '')}" style="min-width:90px" /></td>
      <td><button type="button" class="danger" data-del="\${idx}">删</button></td>
    `;
    tr.querySelectorAll('input,select').forEach(inp => {
      inp.onchange = () => {
        const k = inp.dataset.k;
        if (k === 'active') {
          g.active = inp.checked;
          tr.style.opacity = g.active ? '1' : '0.55';
        } else if (k === 'caseSensitive') {
          g.caseSensitive = inp.checked;
        } else if (k === 'sourceAliases' || k === 'variants') {
          g[k] = inp.value.split(/[|｜,，;；]/).map(s => s.trim()).filter(Boolean);
        } else if (k === 'typeLabel') {
          g.typeLabel = inp.value.trim();
          g.typeKey = BUILTIN_TYPE_KEY[g.typeLabel] || g.typeLabel || 'term';
        } else if (k === 'attributes') {
          try { g.attributes = JSON.parse(inp.value || '{}'); }
          catch (_) { toast('属性 JSON 格式无效'); }
        } else {
          g[k] = inp.value;
        }
        updateGlossaryStats(state.glossary || [], limit, matched.length);
        collectFromUi();
      };
    });
    tr.querySelector('[data-del]').onclick = () => {
      state.glossary.splice(idx, 1);
      renderGlossary();
      collectFromUi();
    };
    tbody.appendChild(tr);
  }
}

function renderCases() {
  el('caseCount').textContent = String(state.cases.length);
  const list = el('caseList');
  list.innerHTML = '';
  if (activeCaseIdx >= state.cases.length) activeCaseIdx = Math.max(0, state.cases.length - 1);
  state.cases.forEach((c, idx) => {
    const div = document.createElement('div');
    div.className = 'case-item' + (idx === activeCaseIdx ? ' active' : '');
    const tags = [];
    if (c.glossaryOverride) tags.push('独立术语');
    if (c.preferencesOverride) tags.push('独立偏好');
    if (c.guidanceHeaderOverride) tags.push('自定义建议头');
    if (c.invertItalic) tags.push('反相斜体');
    if ((c.expectedOutput || '').trim()) tags.push('有预期');
    if (c.contextSizeOverride) tags.push('ctx=' + c.contextSizeOverride);
    div.innerHTML = `
      <div class="row" style="justify-content:space-between">
        <strong>\${esc(c.label || c.id)}</strong>
        <span class="muted">\${esc(tags.join(' · '))}</span>
      </div>
      <div class="muted" style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap">\${esc(c.source)}</div>
    `;
    div.onclick = () => {
      syncActiveCaseFromEditor();
      activeCaseIdx = idx;
      renderCases();
    };
    list.appendChild(div);
  });
  const c = state.cases[activeCaseIdx];
  if (c) {
    el('caseLabel').value = c.label || '';
    el('caseSource').value = c.source || '';
    el('caseExpected').value = c.expectedOutput || '';
    el('caseNote').value = c.reviewNote || '';
    el('caseItalic').checked = !!c.expectItalic;
    el('caseBold').checked = !!c.expectBold;
    el('caseInvertItalic').checked = !!c.invertItalic;
    el('caseContext').value = (c.contextEntries || []).map(e => e.source).join('\\n');
    el('caseNextContext').value = c.nextContext || '';
  }
}

function renderResults(results) {
  lastResults = results || [];
  const area = el('resultsArea');
  if (!lastResults.length) {
    area.innerHTML = '<div class="muted">暂无结果。</div>';
    el('resultSummary').textContent = '';
    return;
  }
  const totalMs = lastResults.reduce((a, r) => a + (r.elapsedMs || 0), 0);
  el('resultSummary').textContent = `\${lastResults.length} 条 · 总耗时 \${totalMs} ms`;
  area.innerHTML = '';
  lastResults.forEach(r => {
    const base = baselineById[r.caseId];
    const liveCase = (state.cases || []).find(c => c.id === r.caseId);
    const expected = (liveCase && liveCase.expectedOutput != null && liveCase.expectedOutput.trim() !== '')
      ? liveCase.expectedOutput
      : (r.expectedOutput || '');
    const note = (liveCase && liveCase.reviewNote != null && liveCase.reviewNote.trim() !== '')
      ? liveCase.reviewNote
      : (r.reviewNote || '');
    const div = document.createElement('div');
    div.className = 'result-card';
    const meta = `耗时 \${r.elapsedMs}ms · in=\${r.promptTokens ?? '-'} cache=\${r.cachedPromptTokens ?? '-'} out=\${r.outputTokens ?? '-'} · ctx=\${r.effectiveContextSize} · \${r.backendLabel || ''}`;
    const warns = (r.warnings || []).length ? `<div style="color:var(--warn)">警告：\${esc(r.warnings.join('；'))}</div>` : '';
    const reps = (r.repairs || []).length ? `<div class="muted">修复：\${esc(r.repairs.join('；'))}</div>` : '';
    const expHtml = expected.trim()
      ? `<div style="margin-top:2px"><div class="muted" style="color:var(--ok)">预期译文</div><div class="out-text" style="border-color:var(--ok)">\${esc(expected)}</div></div>`
      : '';
    const noteHtml = note.trim()
      ? `<div class="muted">批注：\${esc(note)}</div>`
      : '';
    const outHtml = base
      ? `<div class="ab-grid">
           <div><div class="muted">基线 A（\${base.elapsedMs}ms, in=\${base.promptTokens ?? '-'}）</div><div class="out-text">\${esc(base.finalOutput)}</div></div>
           <div><div class="muted">当前 B（\${r.elapsedMs}ms, in=\${r.promptTokens ?? '-'}）</div><div class="out-text">\${esc(r.finalOutput)}</div></div>
         </div>`
      : `<div class="out-text">\${esc(r.finalOutput)}</div>`;
    div.innerHTML = `
      <div class="row" style="justify-content:space-between">
        <strong>\${esc(r.label || r.caseId)}</strong>
        <span class="muted">\${esc(meta)}</span>
      </div>
      \${expHtml}
      \${outHtml}
      \${noteHtml}
      \${warns}
      \${reps}
      <details><summary class="muted" style="cursor:pointer">查看原始输出与 Prompt</summary>
        <div class="muted" style="margin-top:4px">rawOutput:</div>
        <pre class="box">\${esc(r.rawOutput)}</pre>
        <div class="muted" style="margin-top:4px">promptUser:</div>
        <pre class="box">\${esc(r.promptUser)}</pre>
      </details>
    `;
    area.appendChild(div);
  });
}

function openModal(mode, title, hint, text, confirmLabel) {
  modalMode = mode;
  el('modalTitle').textContent = title;
  el('modalHint').textContent = hint;
  el('modalText').value = text || '';
  el('btnModalConfirm').style.display = confirmLabel ? 'inline-flex' : 'none';
  el('btnModalConfirm').textContent = confirmLabel || '';
  el('modalBackdrop').classList.add('open');
}

async function init() {
  const chips = el('prefChips');
  BUILTIN_PREFS.forEach(p => {
    const s = document.createElement('span');
    s.className = 'chip';
    s.textContent = p;
    s.onclick = () => {
      const cur = el('preferences').value.split('\\n').map(x => x.trim()).filter(Boolean);
      if (!cur.includes(p)) {
        cur.push(p);
        el('preferences').value = cur.join('\\n');
        collectFromUi();
      }
    };
    chips.appendChild(s);
  });

  try {
    const saved = localStorage.getItem(STORAGE_KEY);
    if (saved) state = {...state, ...JSON.parse(saved)};
  } catch (_) {}

  const [modelsResp, presetsResp, stateResp] = await Promise.all([
    api('/api/models'),
    api('/api/presets'),
    api('/api/state'),
  ]);
  const ms = el('modelSelect');
  ms.innerHTML = '';
  (modelsResp.models || []).forEach(m => {
    const o = document.createElement('option');
    o.value = m; o.textContent = m;
    ms.appendChild(o);
  });
  const ps = el('presetSelect');
  (presetsResp.presets || []).forEach(p => {
    const o = document.createElement('option');
    o.value = p.id; o.textContent = p.label;
    ps.appendChild(o);
  });
  updateStatusBadge(stateResp.engine || {});
  applyStateToUi();

  el('rawPromptMode').onchange = () => {
    el('rawPromptWrap').style.display = el('rawPromptMode').checked ? 'flex' : 'none';
    collectFromUi();
  };
  el('imEnabled').onchange = () => { updateImHint(); collectFromUi(); };
  el('imPreset').onchange = () => {
    const p = IM_PRESETS[el('imPreset').value];
    if (p) {
      el('imItalicOpen').value = p.italicOpen;
      el('imItalicClose').value = p.italicClose;
      el('imBoldOpen').value = p.boldOpen;
      el('imBoldClose').value = p.boldClose;
    }
    updateImHint();
    collectFromUi();
  };
  ['imItalicOpen', 'imItalicClose', 'imBoldOpen', 'imBoldClose'].forEach(id => {
    el(id).oninput = () => {
      el('imPreset').value = detectImPreset({
        italicOpen: el('imItalicOpen').value,
        italicClose: el('imItalicClose').value,
        boldOpen: el('imBoldOpen').value,
        boldClose: el('imBoldClose').value,
      });
      updateImHint();
      collectFromUi();
    };
  });
  el('rtKV').onchange = () => { if (el('rtKV').checked) el('rtFA').checked = true; collectFromUi(); };
  el('btnFillTemplate').onclick = () => { el('optTemplate').value = DEFAULT_TEMPLATE; collectFromUi(); };
  el('btnClearTemplate').onclick = () => { el('optTemplate').value = ''; collectFromUi(); };
  el('glossarySearch').oninput = () => renderGlossary();
  el('glossaryShowAll').onchange = () => renderGlossary();
  el('btnAddGlossary').onclick = () => {
    state.glossary.push({
      id: 'g_' + Date.now(), source: '', target: '', mode: 'fixed',
      typeKey: 'term', typeLabel: '专名', attributes: {}, note: '',
      priority: 10, active: true, caseSensitive: true,
      groupName: '', scope: 'book', sourceAliases: [], variants: []
    });
    renderGlossary();
  };
  ['caseLabel', 'caseSource', 'caseExpected', 'caseNote', 'caseContext', 'caseNextContext'].forEach(id => {
    el(id).oninput = () => {
      syncActiveCaseFromEditor();
      try { localStorage.setItem(STORAGE_KEY, JSON.stringify(state)); } catch (_) {}
      if (id === 'caseExpected' || id === 'caseNote') {
        if (lastResults.length) renderResults(lastResults);
      }
    };
  });

  el('tabBtnTranslate').onclick = () => switchRightTab('translate');
  el('tabBtnSplit').onclick = () => switchRightTab('split');
  ['splitMode', 'splitTargetChars', 'splitMaxChars', 'splitMinFragmentChars', 'splitMaxTerms'].forEach(id => {
    el(id).onchange = () => runSplitPreview();
  });
  document.querySelectorAll('[data-split-preset]').forEach(btn => {
    btn.onclick = () => {
      const parts = btn.getAttribute('data-split-preset').split(':');
      el('splitMode').value = parts[0];
      el('splitTargetChars').value = parts[1];
      el('splitMaxChars').value = parts[2];
      if (parts.length >= 4) el('splitMaxTerms').value = parts[3];
      runSplitPreview();
    };
  });
  ['splitCaseLabel', 'splitCaseSource', 'splitCaseNote'].forEach(id => {
    el(id).oninput = () => {
      syncActiveSplitCaseFromEditor();
      try { localStorage.setItem(STORAGE_KEY, JSON.stringify(state)); } catch (_) {}
    };
  });
  el('btnAddSplitCase').onclick = () => {
    syncActiveSplitCaseFromEditor();
    ensureSplitCases();
    state.splitCases.push({ id: 's_' + Date.now(), label: '拆句样例 ' + (state.splitCases.length + 1), source: '', reviewNote: '', contextEntries: [], expectItalic: false, expectBold: false });
    activeSplitCaseIdx = state.splitCases.length - 1;
    renderSplitCases();
  };
  el('btnDupSplitCase').onclick = () => {
    syncActiveSplitCaseFromEditor();
    ensureSplitCases();
    const c = state.splitCases[activeSplitCaseIdx];
    if (!c) return;
    const copy = JSON.parse(JSON.stringify(c));
    copy.id = 's_' + Date.now();
    copy.label = (c.label || '拆句样例') + ' (副本)';
    state.splitCases.splice(activeSplitCaseIdx + 1, 0, copy);
    activeSplitCaseIdx++;
    renderSplitCases();
    runSplitPreview();
  };
  el('btnDelSplitCase').onclick = () => {
    ensureSplitCases();
    if (state.splitCases.length <= 1) { toast('至少保留一条拆句样例'); return; }
    state.splitCases.splice(activeSplitCaseIdx, 1);
    activeSplitCaseIdx = Math.max(0, activeSplitCaseIdx - 1);
    renderSplitCases();
    runSplitPreview();
  };
  el('btnImportNotesSplit').onclick = () => openModal(
    'import_notes_split',
    '导入阅读笔记到「拆句测试」',
    '粘贴 App 导出的笔记纯文本，将批量追加到「拆句测试」独立样例列表中。',
    '',
    '批量追加到拆句测试'
  );
  el('btnSplitPreview').onclick = () => runSplitPreview();
  el('btnSplitRunModel').onclick = async () => {
    ensureSplitCases();
    collectFromUi();
    const c = state.splitCases[activeSplitCaseIdx];
    if (!c || !c.source.trim()) { toast('请先输入待拆段落原文'); return; }
    el('splitRunHint').textContent = '分段推理中…';
    el('btnSplitRunModel').disabled = true;
    try {
      const r = await api('/api/run', { config: state, testCase: c });
      updateStatusBadge(r.engine || {});
      const res = r.result;
      const sliceOuts = (res.meta && res.meta.sliceOutputs) || [];
      const sliceSrcs = (res.meta && res.meta.splitSlices) || [];
      const detailHtml = sliceOuts.length
        ? sliceOuts.map((out, i) => `<div class="slice-card"><div class="muted">切片 #\${i + 1}：\${esc(sliceSrcs[i] || '')}</div><div>\${esc(out)}</div></div>`).join('')
        : `<div class="out-text">\${esc(res.finalOutput)}</div>`;
      const wrap = el('splitModelResult');
      wrap.style.display = 'flex';
      wrap.style.flexDirection = 'column';
      wrap.style.gap = '6px';
      wrap.innerHTML = `<div class="muted">模型实跑结果（\${res.elapsedMs}ms · in=\${res.promptTokens ?? '-'} out=\${res.outputTokens ?? '-'}）</div>\${detailHtml}`;
      el('splitRunHint').textContent = '完成';
    } catch (e) {
      el('splitRunHint').textContent = '失败';
      toast('推理失败：' + e.message);
    } finally {
      el('btnSplitRunModel').disabled = false;
    }
  };
  ['caseItalic', 'caseBold', 'caseInvertItalic'].forEach(id => {
    el(id).onchange = () => {
      syncActiveCaseFromEditor();
      try { localStorage.setItem(STORAGE_KEY, JSON.stringify(state)); } catch (_) {}
    };
  });

  el('btnAddCase').onclick = () => {
    syncActiveCaseFromEditor();
    state.cases.push({id: 'c_' + Date.now(), label: '样例 ' + (state.cases.length + 1), source: '', expectedOutput: '', reviewNote: '', contextEntries: [], expectItalic: false, expectBold: false, invertItalic: false});
    activeCaseIdx = state.cases.length - 1;
    renderCases();
  };
  el('btnDupCase').onclick = () => {
    syncActiveCaseFromEditor();
    const c = state.cases[activeCaseIdx];
    if (!c) return;
    const copy = JSON.parse(JSON.stringify(c));
    copy.id = 'c_' + Date.now();
    copy.label = (c.label || '样例') + ' (副本)';
    state.cases.splice(activeCaseIdx + 1, 0, copy);
    activeCaseIdx++;
    renderCases();
  };
  el('btnDelCase').onclick = () => {
    if (state.cases.length <= 1) { toast('至少保留一条样例'); return; }
    state.cases.splice(activeCaseIdx, 1);
    activeCaseIdx = Math.max(0, activeCaseIdx - 1);
    renderCases();
  };

  el('btnLoadPreset').onclick = async () => {
    const id = el('presetSelect').value;
    if (!id) { toast('请先选择一个预设'); return; }
    try {
      const data = await api('/api/preset?id=' + encodeURIComponent(id));
      state = {...data.config, modelPath: el('modelSelect').value || data.config.modelPath};
      activeCaseIdx = 0;
      applyStateToUi();
      toast('已载入预设：' + id);
    } catch (e) { toast('载入失败：' + e.message); }
  };

  el('btnPreview').onclick = async () => {
    collectFromUi();
    const c = state.cases[activeCaseIdx];
    if (!c) return;
    try {
      const r = await api('/api/preview', {config: state, testCase: c});
      const slices = r.splitSlices || [];
      const sliceHeader = slices.length > 1
        ? `=== 拆句切片预览 (\${slices.length} 组) ===\\n` + slices.map((s, i) => `[\${i + 1}] \${s}`).join('\\n') + '\\n\\n'
        : '';
      el('previewBox').textContent = sliceHeader + r.promptUser;
      const rep = r.report || {};
      const trims = (rep.trimmedSections || []).length ? ' · 裁剪:' + rep.trimmedSections.join(',') : '';
      const sliceInfo = slices.length > 1 ? ` · 切片=\${slices.length}` : '';
      el('previewMeta').textContent = `字符=\${rep.promptChars} · 估算tokens=\${rep.estimatedTokens} / ctx=\${r.effectiveContextSize}\${sliceInfo}\${trims}`;
    } catch (e) { toast('预览失败：' + e.message); }
  };

  el('btnRunOne').onclick = async () => {
    collectFromUi();
    const c = state.cases[activeCaseIdx];
    if (!c) return;
    el('runHint').textContent = '推理中…';
    el('btnRunOne').disabled = true; el('btnRunAll').disabled = true;
    try {
      const r = await api('/api/run', {config: state, testCase: c});
      updateStatusBadge(r.engine || {});
      el('previewBox').textContent = r.result.promptUser;
      resultsById[r.result.caseId] = r.result;
      renderResults([r.result]);
      const accCount = (state.cases || []).filter(item => resultsById[item.id]).length;
      el('resultSummary').textContent = `本条完成（已累计 \${accCount} / \${state.cases.length} 条可保存）`;
      el('runHint').textContent = '完成';
    } catch (e) {
      el('runHint').textContent = '失败';
      toast('推理失败：' + e.message);
    } finally {
      el('btnRunOne').disabled = false; el('btnRunAll').disabled = false;
    }
  };

  el('btnRunAll').onclick = async () => {
    collectFromUi();
    el('runHint').textContent = `批跑中（共 \${state.cases.length} 条）…`;
    el('btnRunOne').disabled = true; el('btnRunAll').disabled = true;
    try {
      const r = await api('/api/run_batch', {config: state});
      updateStatusBadge(r.engine || {});
      const list = r.results || [];
      list.forEach(item => { resultsById[item.caseId] = item; });
      renderResults(list);
      el('runHint').textContent = '全部完成';
    } catch (e) {
      el('runHint').textContent = '失败';
      toast('批跑失败：' + e.message);
    } finally {
      el('btnRunOne').disabled = false; el('btnRunAll').disabled = false;
    }
  };

  el('btnSaveBaseline').onclick = () => {
    if (!lastResults.length) { toast('先运行至少一条样例'); return; }
    baselineById = {};
    lastResults.forEach(r => { baselineById[r.caseId] = r; });
    renderResults(lastResults);
    toast('已存为对照基线 A（' + lastResults.length + ' 条）');
  };
  el('btnClearBaseline').onclick = () => { baselineById = {}; renderResults(lastResults); toast('已清空基线 A'); };

  el('btnUnload').onclick = async () => {
    const r = await api('/api/unload', {});
    updateStatusBadge(r.engine || {});
    toast('模型已卸载');
  };

  const triggerXlsxPicker = () => el('xlsxFileInput').click();
  el('btnImportXlsx').onclick = triggerXlsxPicker;
  el('btnImportXlsxCard').onclick = triggerXlsxPicker;
  el('xlsxFileInput').onchange = async (ev) => {
    const file = ev.target.files && ev.target.files[0];
    if (!file) return;
    try {
      const buf = await file.arrayBuffer();
      const bytes = new Uint8Array(buf);
      let bin = '';
      for (let i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
      const base64 = btoa(bin);
      const merge = el('xlsxMergeMode').checked;
      const applyExtras = el('xlsxApplyExtras').checked;
      const r = await api('/api/import_xlsx', {
        base64,
        mode: merge ? 'merge' : 'replace',
        currentGlossary: state.glossary || []
      });
      state.glossary = r.glossary || [];
      let wbNote = '';
      if (applyExtras && r.hasExtras) {
        if (r.worldbookEnabled === false) {
          wbNote = ' · 表2世界书已停用未覆盖';
        } else if (r.worldbook) {
          state.worldbook = r.worldbook;
        }
        if ((r.preferences || []).length) state.preferences = r.preferences;
        if (r.postReplace && ((r.postReplace.book && (r.postReplace.book.rules.length || r.postReplace.book.excludeSourceWords.length)) || (r.postReplace.collection && (r.postReplace.collection.rules.length || r.postReplace.collection.excludeSourceWords.length)))) {
          state.postReplace = r.postReplace;
        }
      }
      applyStateToUi();
      collectFromUi();
      const warnSuffix = (r.warnings || []).length ? ' · 警告: ' + r.warnings.length : '';
      toast('已导入 XLSX 术语 ' + r.importedCount + ' 条（别名 ' + (r.withAliasesCount ?? 0) + ' · 变体 ' + (r.withVariantsCount ?? 0) + ' · 属性 ' + (r.withAttributesCount ?? 0) + ' · 建议 ' + (r.guidanceCount ?? 0) + '）' + wbNote + warnSuffix);
    } catch (e) {
      toast('XLSX 导入失败：' + e.message);
    } finally {
      ev.target.value = '';
    }
  };

  el('btnImportNotes').onclick = () => openModal(
    'import_notes_text',
    '导入阅读笔记纯文本',
    '粘贴 App 导出的笔记纯文本（支持仅日期、缺省颜色、忽略引号前标签），将批量追加为测试样例。',
    '',
    '批量追加样例'
  );
  el('btnImportDebug').onclick = () => openModal(
    'import_debug',
    '导入 App 翻译调试 JSON',
    '粘贴 App 中「翻译调试 → 复制 JSON」得到的完整记录。',
    '',
    '导入并还原'
  );
  el('btnExportApp').onclick = async () => {
    collectFromUi();
    const r = await api('/api/export_app_config', {config: state});
    openModal(
      'export_app',
      '导出 App 兼容配置 JSON',
      '含 modelRuntimeConfig / translationOptionsConfig / customPromptTemplate / worldbook / preferences / glossary。',
      JSON.stringify(r, null, 2),
      ''
    );
  };
  el('btnSaveResults').onclick = async () => {
    collectFromUi();
    const collected = [];
    (state.cases || []).forEach(c => {
      const hit = resultsById[c.id] || lastResults.find(item => item.caseId === c.id);
      if (!hit) return;
      collected.push({
        ...hit,
        expectedOutput: c.expectedOutput || '',
        reviewNote: c.reviewNote || '',
      });
    });
    if (!collected.length) {
      toast('请先运行至少一条样例后再保存对比结果');
      return;
    }
    const name = prompt('保存到 tool/playground_local/ 的精简结果文件名（不含扩展名）：', 'p36c_eval_results');
    if (!name) return;
    const r = await api('/api/local_files', {
      action: 'save_results',
      name,
      config: state,
      results: collected,
      baseline: baselineById,
    });
    const kb = r.bytes ? (' · ' + (r.bytes / 1024).toFixed(1) + ' KB') : '';
    toast('已保存精简对比结果（' + r.resultCount + ' 条' + kb + '）：' + r.path);
  };

  el('btnSaveLocal').onclick = async () => {
    collectFromUi();
    const name = prompt('保存到 tool/playground_local/ 下的文件名（不含扩展名）：', 'my_session');
    if (!name) return;
    const r = await api('/api/local_files', {action: 'save', name, config: state});
    toast('已保存：' + r.path);
  };
  el('btnLoadLocal').onclick = async () => {
    const list = await api('/api/local_files');
    const files = list.files || [];
    if (!files.length) { toast('tool/playground_local/ 暂无保存的 JSON'); return; }
    const pick = prompt('输入要加载的文件名：\\n' + files.join('\\n'), files[0]);
    if (!pick) return;
    const r = await api('/api/local_files', {action: 'load', name: pick});
    if (r.v2Results) {
      const mapped = (r.items || []).map(it => ({
        caseId: it.caseId,
        label: it.label,
        sourceText: it.wireSource || it.source || '',
        rawOutput: it.rawOutput || it.output || '',
        finalOutput: it.output || '',
        expectedOutput: it.expected || '',
        reviewNote: it.reviewNote || '',
        warnings: it.warnings || [],
        repairs: it.repairs || [],
        matchedFixedTerms: it.matchedFixedTerms || [],
        matchedGuidanceTerms: it.matchedGuidanceTerms || [],
        elapsedMs: it.metrics ? (it.metrics.ms ?? 0) : 0,
        promptTokens: it.metrics ? it.metrics.in : null,
        cachedPromptTokens: it.metrics ? it.metrics.cache : null,
        outputTokens: it.metrics ? it.metrics.out : null,
        effectiveContextSize: r.summary ? (r.summary.contextSize || 2048) : 2048,
        backendLabel: '已加载结果',
        promptUser: '（精简结果文件未包含完整 Prompt）',
      }));
      renderResults(mapped);
      toast('已加载精简对比结果（' + mapped.length + ' 条，未覆盖当前术语库）');
      return;
    }
    state = r.config;
    activeCaseIdx = 0;
    if (r.baseline) baselineById = r.baseline;
    applyStateToUi();
    if (r.results) renderResults(r.results);
    toast('已加载：' + pick);
  };

  el('btnCloseModal').onclick = () => el('modalBackdrop').classList.remove('open');
  el('btnModalCopy').onclick = async () => {
    await navigator.clipboard.writeText(el('modalText').value);
    toast('已复制');
  };
  el('btnModalConfirm').onclick = async () => {
    if (modalMode === 'import_debug') {
      try {
        const r = await api('/api/import_debug_json', {rawJson: el('modalText').value});
        state = {...r.config, modelPath: el('modelSelect').value || r.config.modelPath};
        activeCaseIdx = 0;
        applyStateToUi();
        el('modalBackdrop').classList.remove('open');
        toast('已还原调试现场');
      } catch (e) { toast('解析失败：' + e.message); }
    } else if (modalMode === 'import_notes_text') {
      try {
        const r = await api('/api/import_notes_text', {rawText: el('modalText').value});
        const items = r.cases || [];
        if (!items.length) { toast('未识别到可导入的笔记'); return; }
        state.cases = [...(state.cases || []), ...items];
        activeCaseIdx = state.cases.length - items.length;
        renderCases();
        collectFromUi();
        el('modalBackdrop').classList.remove('open');
        toast('已导入 ' + items.length + ' 条笔记为翻译测试样例');
      } catch (e) { toast('解析失败：' + e.message); }
    } else if (modalMode === 'import_notes_split') {
      try {
        const r = await api('/api/import_notes_text', {rawText: el('modalText').value});
        const items = r.cases || [];
        if (!items.length) { toast('未识别到可导入的笔记'); return; }
        ensureSplitCases();
        state.splitCases = [...state.splitCases, ...items];
        activeSplitCaseIdx = state.splitCases.length - items.length;
        renderSplitCases();
        collectFromUi();
        el('modalBackdrop').classList.remove('open');
        toast('已导入 ' + items.length + ' 条笔记为拆句测试样例');
        runSplitPreview();
      } catch (e) { toast('解析失败：' + e.message); }
    }
  };
}

init().catch(e => toast('初始化失败：' + e.message));
</script>
</body>
</html>''';
}
