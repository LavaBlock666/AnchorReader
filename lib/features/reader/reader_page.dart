import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/translation_service.dart';
import '../../domain/translation/page_text_splitter.dart';
import '../../domain/translation/translation_style.dart';
import '../glossary/glossary_page.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.book,
    required this.repository,
    required this.translationService,
    this.initialFontSize = BookRepository.defaultFontSize,
    this.initialVerticalScroll = false,
    this.initialStyleId,
  });

  final ShelfBook book;
  final BookRepository repository;
  final TranslationService translationService;

  /// Display preferences are resolved before the page is opened so the
  /// rendition is created once with the final flow/size.
  final double initialFontSize;
  final bool initialVerticalScroll;
  final String? initialStyleId;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final EpubController _controller = EpubController();
  final ValueNotifier<double> _progressNotifier = ValueNotifier<double>(0);

  String? _currentCfi;
  String? _currentChapterTitle;
  double _progress = 0;
  late double _fontSize;
  late bool _verticalScroll;
  late TranslationStyle _style;
  String? _pendingAnchorCfi;
  DateTime? _flowSwitchStartedAt;
  int _restoreToken = 0;
  double? _pendingScrollFraction;
  double _scrollSensitivity = 1.0;
  double _scrollInertia = 0.5;
  bool _diagnosticsBusy = false;
  final ValueNotifier<String?> _batchStatus = ValueNotifier<String?>(null);
  bool _batchCancel = false;
  bool _loaded = false;
  bool _showControls = true;
  String _title = '';
  String _author = '';
  Timer? _saveTimer;
  _InlineTranslation? _inline;

  @override
  void initState() {
    super.initState();
    _currentCfi = widget.book.cfi;
    _currentChapterTitle = widget.book.chapterTitle;
    _progress = widget.book.progress;
    _progressNotifier.value = widget.book.progress;
    _title = widget.book.title;
    _author = widget.book.author;
    _loadScrollTuning();
    _fontSize = widget.initialFontSize.clamp(
      BookRepository.minFontSize,
      BookRepository.maxFontSize,
    );
    _verticalScroll = widget.initialVerticalScroll;
    _style = TranslationStyle.byId(widget.initialStyleId);
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _progressNotifier.dispose();
    _batchStatus.dispose();
    unawaited(_saveProgress());
    super.dispose();
  }

  void _queueSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_saveProgress());
    });
  }

  Future<void> _saveProgress() async {
    final cfi = _currentCfi;
    if (cfi == null || cfi.isEmpty) return;
    try {
      await widget.repository.saveProgress(
        bookId: widget.book.id,
        cfi: cfi,
        cfiEnd: null,
        progress: _progress,
        chapterTitle: _currentChapterTitle,
      );
    } catch (_) {
      // Reading must not be interrupted by a transient persistence failure.
    }
  }

  Future<void> _applyFontSize(double value) async {
    final next = value.clamp(
      BookRepository.minFontSize,
      BookRepository.maxFontSize,
    ).toDouble();
    if (next == _fontSize) return;

    final anchorCfi = _currentCfi;
    setState(() => _fontSize = next);
    await _controller.setFontSize(fontSize: next);
    if (anchorCfi != null && anchorCfi.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (mounted) _controller.display(cfi: anchorCfi);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      _currentCfi = anchorCfi;
      await widget.repository.saveProgress(
        bookId: widget.book.id,
        cfi: anchorCfi,
        progress: _progress,
      );
    }
    await widget.repository.setFontSize(next);
  }

  Future<void> _applyFlow(bool vertical) async {
    if (vertical == _verticalScroll) return;
    final anchorCfi = _currentCfi ?? widget.book.cfi;
    final fraction = _verticalScroll ? await _scrollFraction() : _progress;
    if (anchorCfi != null) _currentCfi = anchorCfi;
    await _saveProgress();
    setState(() {
      _verticalScroll = vertical;
      _inline = null;
    });
    await widget.repository.setVerticalScroll(vertical);
    // Runtime flow switch: epub.js clears and re-displays at the same CFI, so
    // there is no reload and no book re-parse. Snap is read by the manager when
    // updateFlow runs, so set it before switching.
    await _evalJs(
      '(function(){try{rendition.settings.snap = $vertical; '
      'if (rendition.manager && rendition.manager.settings) '
      'rendition.manager.settings.snap = $vertical; return true;}catch(e){return false;}})()',
    );
    await _applyScrollConfig(vertical);
    await _controller.setFlow(
      flow: vertical ? EpubFlow.scrolled : EpubFlow.paginated,
    );
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted) return;
    if (vertical) {
      await _installScrollBridge();
      await _installTapBridge();
      if (fraction != null) await _applyScrollFraction(fraction, anchorCfi);
    } else {
      if (anchorCfi != null && anchorCfi.isNotEmpty) {
        _controller.display(cfi: anchorCfi);
      }
    }
  }

  Future<void> _loadScrollTuning() async {
    try {
      final tuning = await widget.repository.getScrollTuning();
      if (!mounted) return;
      _scrollSensitivity = tuning.sensitivity;
      _scrollInertia = tuning.inertia;
      await _pushScrollTuning();
    } catch (_) {}
  }

  double get _friction => 0.95 + _scrollInertia.clamp(0, 1) * 0.03;

  Future<void> _pushScrollTuning() async {
    final script =
        '(function(){window.__arScrollTuning = {sensitivity: '
        '${_scrollSensitivity.toStringAsFixed(2)}, friction: '
        '${_friction.toStringAsFixed(3)}, inertia: '
        '${_scrollInertia.toStringAsFixed(2)}}; '
        'try{window.__arApplyScrollConfig && window.__arApplyScrollConfig();}catch(e){} '
        'return true;})()';
    try {
      await _evalJs(script);
    } catch (_) {}
  }

  Future<void> _toggleScrollEngine() async {
    try {
      final mode = await _evalJs(
        "(function(){window.__arScrollMode = window.__arScrollMode === 'native' "
        "? 'manual' : 'native'; "
        "try{if(window.__arScrollBridge) window.__arScrollBridge.applyMode();}catch(e){}"
        "return window.__arScrollMode;})()",
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('滚动引擎：$mode')),
      );
    } catch (_) {}
  }

  Future<void> _showScrollTuningDialog() async {
    var sensitivity = _scrollSensitivity;
    var inertia = _scrollInertia;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('滚动手感'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('灵敏度 ${sensitivity.toStringAsFixed(2)}'),
              Slider(
                value: sensitivity,
                min: 0.5,
                max: 1.2,
                divisions: 14,
                onChanged: (value) =>
                    setDialogState(() => sensitivity = value),
              ),
              const SizedBox(height: 8),
              Text('惯性 ${(inertia * 100).round()}%'),
              Slider(
                value: inertia,
                min: 0,
                max: 1,
                divisions: 10,
                onChanged: (value) => setDialogState(() => inertia = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    setState(() {
      _scrollSensitivity = sensitivity;
      _scrollInertia = inertia;
    });
    await widget.repository.setScrollTuning(
      sensitivity: sensitivity,
      inertia: inertia,
    );
    await _pushScrollTuning();
  }

  void _turnPage(bool forward) {
    if (_verticalScroll) return;
    if (forward) {
      _controller.next();
    } else {
      _controller.prev();
    }
  }

  void _showFontDialog() {
    var temp = _fontSize;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('阅读字号'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${temp.round()} pt'),
              Slider(
                value: temp,
                min: BookRepository.minFontSize,
                max: BookRepository.maxFontSize,
                divisions: 16,
                label: '${temp.round()}',
                onChanged: (value) => setDialogState(() => temp = value),
                onChangeEnd: (value) => unawaited(_applyFontSize(value)),
              ),
              const Text('字号变化后会用当前 CFI 重新定位。'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  void _openGlossary() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GlossaryPage(
          bookId: widget.book.id,
          bookTitle: widget.book.title,
          collectionId: widget.book.collectionId,
          collectionName: widget.book.collectionName,
        ),
      ),
    );
  }

  void _showCfiDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('CFI'),
        content: SelectableText(
          _currentCfi ?? widget.book.cfi ?? '尚未获得 CFI',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<dynamic> _evalJs(String script) async {
    final web = _controller.webViewController;
    if (web == null) throw StateError('阅读器尚未就绪');
    try {
      return await web
          .callAsync('eval', <dynamic>[script])
          .timeout(const Duration(seconds: 6));
    } catch (_) {
      return await web
          .callMethod('eval', <dynamic>[script])
          .timeout(const Duration(seconds: 6));
    }
  }

  Future<Map<String, dynamic>?> _paragraphAt(double x, double y) async {
    final script =
        '''
(function() {
  try {
    var vw = window.innerWidth;
    var vh = window.innerHeight;
    var px = ${jsonEncode(x)} * vw;
    var py = ${jsonEncode(y)} * vh;
    var all = rendition.getContents();
    for (var i = 0; i < all.length; i++) {
      var contents = all[i];
      var iframe = contents.document.defaultView.frameElement;
      if (!iframe) continue;
      var frame = iframe.getBoundingClientRect();
      if (px < frame.left || px > frame.right ||
          py < frame.top || py > frame.bottom) continue;
      var doc = contents.document;
      var lx = px - frame.left;
      var ly = py - frame.top;
      var block = null;
      try {
        var caret = doc.caretRangeFromPoint
            ? doc.caretRangeFromPoint(lx, ly)
            : null;
        var node = caret ? caret.startContainer : null;
        while (node && node !== doc.body) {
          if (node.nodeType === 1 &&
              /^(P|LI|H1|H2|H3|H4|H5|H6|BLOCKQUOTE)\$/.test(node.tagName)) {
            block = node;
            break;
          }
          node = node.parentNode;
        }
      } catch (e) {}
      if (!block) {
        var el = doc.elementFromPoint(lx, ly);
        if (el && el.closest) {
          block = el.closest('p,li,h1,h2,h3,h4,h5,h6,blockquote');
        }
      }
      if (!block || block === doc.body) continue;
      var text = (block.innerText || block.textContent || '')
          .replace(/\\s+/g, ' ').trim();
      if (!text) continue;
      var cfi = null;
      if (typeof contents.cfiFromRange === 'function') {
        try {
          var range = contents.document.createRange();
          range.selectNodeContents(block);
          cfi = contents.cfiFromRange(range);
        } catch (e) {}
      }
      if (!cfi && typeof contents.cfiFromNode === 'function') {
        try {
          cfi = contents.cfiFromNode(block);
        } catch (e) {}
      }
      if (!cfi) continue;
      var box = block.getBoundingClientRect();
      return {
        ok: true,
        text: text,
        cfi: String(cfi),
        left: frame.left + box.left,
        top: frame.top + box.top,
        width: box.width,
        height: box.height
      };
    }
  } catch (e) {
    return {ok: false, error: String(e)};
  }
  return {ok: false, error: 'no-paragraph'};
})()
''';
    final raw = await _evalJs(script);
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return null;
  }

  Rect _rectFromInfo(Map<String, dynamic> info) {
    final left = (info['left'] as num?)?.toDouble() ?? 12;
    final top = (info['top'] as num?)?.toDouble() ?? 12;
    final width = (info['width'] as num?)?.toDouble() ?? 300;
    final height = (info['height'] as num?)?.toDouble() ?? 24;
    return Rect.fromLTWH(left, top, width, height);
  }

  Future<void> _translateAt(double x, double y) async {
    if (!_loaded) return;
    try {
      _controller.clearSelection();
      final info = await _paragraphAt(x, y);
      if (info == null || info['ok'] != true) {
        if (!mounted) return;
        final reason = info?['error']?.toString();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              reason == null ? '请双击正文段落。' : '未找到段落：$reason',
            ),
          ),
        );
        return;
      }
      final text = (info['text'] as String? ?? '').trim();
      final cfi = info['cfi'] as String? ?? '';
      if (text.isEmpty || cfi.isEmpty) return;

      // The JS rect is already relative to the WebView and reliably includes
      // the paragraph height. getRectFromCfi can return an empty rect for a
      // collapsed range, which would put the card at the top of the page.
      final rect = _rectFromInfo(info);
      if (!mounted) return;
      setState(() {
        _inline = _InlineTranslation(
          cfi: cfi,
          source: text,
          rect: rect,
          loading: true,
        );
      });

      final results = await widget.translationService.translateBlocks(
        bookId: widget.book.id,
        blocks: <String>[text],
        cfiStart: cfi,
        style: _style,
      );
      final first = results.isEmpty ? null : results.first;
      if (!mounted) return;
      setState(() {
        _inline = _InlineTranslation(
          id: first?.id ?? '',
          cfi: cfi,
          source: text,
          target: first?.targetText ?? '',
          rect: rect,
          loading: false,
          userEdited: first?.userEdited ?? false,
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        final current = _inline;
        if (current != null) {
          _inline = current.copyWith(loading: false, error: '$error');
        }
      });
    }
  }

  Future<void> _saveInlineEdit(String text) async {
    final current = _inline;
    if (current == null || current.id.isEmpty) return;
    await widget.translationService.saveUserEdit(
      translationId: current.id,
      targetText: text,
    );
    if (!mounted) return;
    final latest = _inline;
    if (latest == null || latest.id != current.id) return;
    setState(() {
      _inline = latest.copyWith(target: text.trim(), userEdited: true);
    });
  }

  Future<Map<String, dynamic>?> _scrollDiagnostics() async {
    const script = '''
(function(){
  try {
    var m = rendition.manager;
    var c = m && m.container;
    var stage = m && m.stage;
    var el = stage && (stage.element || stage.dom);
    var overflowY = null;
    try {
      if (c) overflowY = getComputedStyle(c).overflowY;
      else if (el) overflowY = getComputedStyle(el).overflowY;
    } catch (e) {}
    var viewCount = null;
    try {
      if (m && m.views) {
        if (m.views.all) viewCount = m.views.all().length;
        else if (m.views._views) viewCount = m.views._views.length;
      }
    } catch (e) {}
    var se = document.scrollingElement || document.documentElement;
    var frames = [];
    try {
      rendition.getContents().forEach(function(contents){
        var f = contents.document.defaultView.frameElement;
        if (!f) return;
        var cs = getComputedStyle(f);
        var de = contents.document.documentElement;
        frames.push({
          h: Math.round(f.getBoundingClientRect().height),
          innerScroll: de.scrollHeight - de.clientHeight,
          touchAction: cs.touchAction,
          pointerEvents: cs.pointerEvents
        });
      });
    } catch (e) {}
    var viewer = document.getElementById('viewer');
    return {
      ok: true,
      flow: rendition.settings ? rendition.settings.flow : null,
      isPaginated: m ? !!m.isPaginated : null,
      axis: m && m.settings ? m.settings.axis : null,
      snap: m ? !!m.snapper : null,
      overflowY: overflowY,
      scrollTop: c ? Math.round(c.scrollTop) : null,
      scrollHeight: c ? c.scrollHeight : null,
      clientHeight: c ? c.clientHeight : null,
      views: viewCount,
      bridge: !!(window.__arScrollBridge),
      topCfi: (function(){
        try {
          var contents = rendition.getContents();
          for (var i = 0; i < contents.length; i++) {
            var ct = contents[i];
            var doc = ct.document;
            if (!doc || !doc.body) continue;
            var frame = doc.defaultView.frameElement;
            if (!frame) continue;
            var fTop = frame.getBoundingClientRect().top;
            var blocks = doc.body.querySelectorAll('p,li,h1,h2,h3,h4,h5,h6,blockquote');
            for (var j = 0; j < blocks.length; j++) {
              var r = blocks[j].getBoundingClientRect();
              if (r.height <= 0) continue;
              var absBottom = fTop + r.bottom;
              if (absBottom < 2) continue;
              var range = doc.createRange();
              range.selectNodeContents(blocks[j]);
              range.collapse(true);
              var cfi = ct.cfiFromRange ? ct.cfiFromRange(range) : null;
              return cfi ? String(cfi) : null;
            }
          }
        } catch (e) {}
        return null;
      })(),
      atStart: c ? c.scrollTop <= 1 : null,
      winScrollY: Math.round(window.scrollY || 0),
      docScrollTop: se ? Math.round(se.scrollTop) : null,
      bodyOverflowY: getComputedStyle(document.body).overflowY,
      viewerOverflowY: viewer ? getComputedStyle(viewer).overflowY : null,
      viewerHeight: viewer ? Math.round(viewer.getBoundingClientRect().height) : null,
      frames: frames
    };
  } catch (e) { return {ok:false, error:String(e)}; }
})()
''';
    final raw = await _evalJs(script);
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  /// In scrolled flow the EPUB content lives in an expanded iframe, so touch
  /// drags scroll the iframe's own small overflow instead of the stage
  /// scroller. Forward the drag to the stage container and add simple inertia.
  Future<double?> _scrollFraction() async {
    const script = '''
(function(){
  try {
    var c = rendition.manager.container;
    if (!c) return null;
    var max = c.scrollHeight - c.clientHeight;
    if (max <= 0) return 0;
    return c.scrollTop / max;
  } catch (e) { return null; }
})()
''';
    try {
      final raw = await _evalJs(script);
      if (raw is num) return raw.toDouble().clamp(0, 1).toDouble();
      if (raw is String) {
        final parsed = double.tryParse(raw);
        if (parsed != null) return parsed.clamp(0, 1).toDouble();
      }
    } catch (_) {}
    return null;
  }

  /// Restores the viewport once after a flow switch. A single pass keeps the
  /// switch fast; repeated correction loops made the page visibly jump.
  Future<void> _applyScrollFraction(double fraction, String? cfi) async {
    final token = ++_restoreToken;
    await Future<void>.delayed(const Duration(milliseconds: 220));
    if (!mounted || !_verticalScroll || token != _restoreToken) return;
    if (!mounted || !_verticalScroll) return;
    final value = fraction.clamp(0, 1).toDouble();
    final script =
        '''
(function(){
  try {
    var c = rendition.manager.container;
    if (!c) return false;
    var max = c.scrollHeight - c.clientHeight;
    c.scrollTop = Math.max(0, max * $value);
    return true;
  } catch (e) { return false; }
})()
''';
    try {
      await _evalJs(script);
    } catch (_) {}
    await Future<void>.delayed(const Duration(milliseconds: 120));
    if (!mounted || !_verticalScroll) return;
    final visible = await _topVisibleCfi();
    if (visible != null && cfi != null && !_sameBlock(visible, cfi)) {
      await _scrollToCfi(cfi);
    }
    if (cfi != null) {
      _currentCfi = cfi;
    } else if (visible != null) {
      _currentCfi = visible;
    }
  }

  /// Startup restore for scrolled mode: one scroll pass is enough once layout
  /// is ready; the old multi-retry loop caused visible jumps.
  void _restoreScrolledAnchor(String? cfi) {
    if (!_verticalScroll || cfi == null || cfi.isEmpty) return;
    final token = ++_restoreToken;
    unawaited(() async {
      await Future<void>.delayed(const Duration(milliseconds: 260));
      if (!mounted || !_verticalScroll || token != _restoreToken) return;
      await _scrollToCfi(cfi);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted) return;
      final visible = await _topVisibleCfi();
      if (visible != null && _sameBlock(visible, cfi)) {
        _currentCfi = cfi;
      }
    }());
  }

  /// Recovers the rare blank rendition (epub.js can finish loading with zero
  /// views if display() raced the initial layout).
  Future<void> _ensureRendered(String? cfi) async {
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    try {
      final count = await _evalJs(
        "(function(){try{return rendition.getContents().length;}catch(e){return -1;}})()",
      );
      final empty = count is num && count == 0;
      if (empty) {
        final target = cfi ?? widget.book.cfi;
        if (target != null && target.isNotEmpty) {
          _controller.display(cfi: target);
        }
      }
    } catch (_) {}
  }

  /// Locks page turning and preloads neighbouring sections in scrolled mode.
  Future<void> _applyScrollConfig(bool scrolled) async {
    final script =
        '(function(){try{'
        'window.__arScrollLock = $scrolled; '
        'window.__arApplyScrollConfig = window.__arApplyScrollConfig || function(){'
        'try{ if (window.__arScrollLock && rendition.manager && rendition.manager.snapper) {'
        'rendition.manager.snapper.destroy(); rendition.manager.snapper = null; } }catch(e){}'
        'try{ if (rendition.manager && rendition.manager.settings) {'
        'rendition.manager.settings.offset = 1500; '
        'rendition.manager.settings.offsetDelta = 800; } }catch(e){}'
        '};'
        'if (!rendition.__arPatched) {'
        'rendition.__arPatched = true;'
        'var n = rendition.next.bind(rendition);'
        'var p = rendition.prev.bind(rendition);'
        'rendition.next = function(){ if (window.__arScrollLock) return; return n(); };'
        'rendition.prev = function(){ if (window.__arScrollLock) return; return p(); };'
        '}'
        'window.__arApplyScrollConfig();'
        'return true;}catch(e){return false;}})()';
    try {
      await _evalJs(script);
    } catch (_) {}
  }

  /// Registers a JS double-tap detector. Detecting taps in the page lets us
  /// ignore drags, so scrolling never fires the inline translation.
  Future<bool> _installTapBridge() async {
    const script = '''
(function(){
  try {
    if (window.__arTapBridge) { window.__arTapBridge.refresh(); return true; }
    var last = null;
    var st = { x: 0, y: 0, t: 0, moved: false, active: false };
    function attach(contents) {
      var doc = contents && contents.document;
      if (!doc || doc.__arTapBound) return;
      doc.__arTapBound = true;
      doc.addEventListener('touchstart', function(e){
        if (!e.touches || e.touches.length !== 1) return;
        st.x = e.touches[0].clientX;
        st.y = e.touches[0].clientY;
        st.t = performance.now();
        st.moved = false;
        st.active = true;
      }, { passive: true, capture: true });
      doc.addEventListener('touchmove', function(e){
        if (!st.active || !e.touches || e.touches.length !== 1) return;
        if (Math.abs(e.touches[0].clientX - st.x) > 8 ||
            Math.abs(e.touches[0].clientY - st.y) > 8) {
          st.moved = true;
        }
      }, { passive: true, capture: true });
      doc.addEventListener('touchend', function(){
        if (!st.active) return;
        st.active = false;
        var now = performance.now();
        if (st.moved || now - st.t > 300) { last = null; return; }
        var frame = doc.defaultView && doc.defaultView.frameElement;
        if (!frame) return;
        var r = frame.getBoundingClientRect();
        var x = (r.left + st.x) / window.innerWidth;
        var y = (r.top + st.y) / window.innerHeight;
        if (last && now - last.t < 360 &&
            Math.abs(x - last.x) < 0.06 && Math.abs(y - last.y) < 0.06) {
          last = null;
          try {
            window.flutter_inappwebview.callHandler('arDoubleTap', x, y);
          } catch (e) {}
          return;
        }
        last = { x: x, y: y, t: now };
      }, { passive: true, capture: true });
    }
    window.__arTapBridge = {
      refresh: function() {
        try { rendition.getContents().forEach(attach); } catch (e) {}
      }
    };
    window.__arTapBridge.refresh();
    [200, 600, 1200].forEach(function(ms){
      setTimeout(function(){
        if (window.__arTapBridge) window.__arTapBridge.refresh();
      }, ms);
    });
    try {
      rendition.on('relocated', function(){
        setTimeout(function(){
          if (window.__arTapBridge) window.__arTapBridge.refresh();
        }, 80);
      });
    } catch (e) {}
    return true;
  } catch (e) { return false; }
})()
''';
    try {
      final raw = await _evalJs(script);
      return raw == true || raw == 'true';
    } catch (_) {
      return false;
    }
  }

  void _bindDoubleTap() {
    final web = _controller.webViewController;
    if (web == null) return;
    web.addHandler('arDoubleTap', (args) {
      if (args.length < 2) return null;
      final x = (args[0] as num).toDouble();
      final y = (args[1] as num).toDouble();
      if (!mounted) return null;
      unawaited(_translateAt(x, y));
      return null;
    });
  }

  Future<bool> _installScrollBridge() async {
    const script = '''
(function(){
  try {
    if (window.__arScrollBridge) { window.__arScrollBridge.refresh(); return true; }
    window.__arScrollMode = window.__arScrollMode || 'manual';
    var SLOP = 4;
    var FRAME = 16.7;
    var state = {
      active: false, dead: true, startY: 0, lastY: 0,
      delta: 0, raf: 0, samples: [], lastDrag: 0, c: null,
      startT: 0, dragDistance: 0, baseTop: 0, dragTotal: 0
    };
    function tuning() {
      return window.__arScrollTuning || { sensitivity: 1.0, friction: 0.965 };
    }
    function container() {
      if (state.c && state.c.isConnected) return state.c;
      var m = rendition && rendition.manager;
      state.c = m && m.container ? m.container : null;
      return state.c;
    }
    function applyDelta(dy) {
      var c = container();
      if (!c || !dy) return { applied: 0, atEdge: false };
      var max = Math.max(0, c.scrollHeight - c.clientHeight);
      var real = c.scrollTop;
      var next = real + dy;
      if (next < 0) next = 0;
      if (next > max) next = max;
      var applied = next - real;
      if (applied) c.scrollTop = next;
      var atEdge = (next <= 0 && dy < 0) || (next >= max && dy > 0);
      return { applied: applied, atEdge: atEdge };
    }
    function flush() {
      state.raf = 0;
      if (!state.delta) return;
      var dy = state.delta;
      state.delta = 0;
      applyDelta(dy);
    }
    function schedule() {
      if (!state.raf) state.raf = requestAnimationFrame(flush);
    }
    function stopInertia() {
      if (state.raf) { cancelAnimationFrame(state.raf); state.raf = 0; }
      state.delta = 0;
    }
    function velocity() {
      var s = state.samples;
      if (s.length < 2) return 0;
      var dt = state.samples[s.length - 1].t - state.startT;
      if (dt < 40) return 0;
      // Whole-gesture average: synthetic/sparse touch events cannot produce a
      // huge spike, which used to send the page flying after release.
      var v = (state.startY - state.lastY) / dt;
      var cap = 2.0 + (tuning().inertia || 0.5) * 2.0;
      if (v > cap) v = cap;
      if (v < -cap) v = -cap;
      return v;
    }
    function fling(v) {
      if (Math.abs(v) < 0.12) return;
      var travelled = 0;
      var inertia = tuning().inertia;
      if (typeof inertia !== 'number') inertia = 0.5;
      var limit = Math.min(2600, state.dragDistance * (1.2 + inertia * 3.0) + 120);
      var friction = tuning().friction || 0.965;
      var last = performance.now();
      function step(now) {
        state.raf = 0;
        var dt = Math.min(40, Math.max(1, now - last));
        last = now;
        var dy = v * dt;
        if (travelled + Math.abs(dy) > limit) dy = 0;
        var result = applyDelta(dy);
        travelled += Math.abs(result.applied);
        if (result.atEdge) return;
        v *= Math.pow(friction, dt / FRAME);
        if (Math.abs(v) < 0.12) return;
        state.raf = requestAnimationFrame(step);
      }
      state.raf = requestAnimationFrame(step);
    }
    function onStart(e) {
      if (window.__arScrollMode === 'native') return;
      if (typeof hasActiveSelection === 'function' && hasActiveSelection()) return;
      stopInertia();
      state.active = true;
      state.dead = true;
      state.startY = e.touches[0].clientY;
      state.lastY = state.startY;
      state.lastDrag = 0;
      state.startT = performance.now();
      state.dragDistance = 0;
      state.dragTotal = 0;
      var c = container();
      state.baseTop = c ? c.scrollTop : 0;
      if (c) {
        c.style.transition = 'none';
        c.style.willChange = 'transform';
      }
      state.samples = [{ y: state.startY, t: performance.now() }];
    }
    function onMove(e) {
      if (window.__arScrollMode === 'native') return;
      if (!state.active) return;
      if (typeof hasActiveSelection === 'function' && hasActiveSelection()) return;
      var y = e.touches[0].clientY;
      if (state.dead) {
        if (Math.abs(y - state.startY) < SLOP) return;
        state.dead = false;
      }
      var sensitivity = tuning().sensitivity || 1;
      var dy = (state.lastY - y) * sensitivity;
      state.lastY = y;
      state.lastDrag = dy;
      state.dragDistance += Math.abs(dy);
      state.samples.push({ y: y, t: performance.now() });
      if (state.samples.length > 12) state.samples.shift();
      var c = container();
      if (c) {
        var max = Math.max(0, c.scrollHeight - c.clientHeight);
        var next = state.baseTop + state.dragTotal + dy;
        if (next < 0) next = 0;
        if (next > max) next = max;
        state.dragTotal = next - state.baseTop;
        // Move a compositor layer during the drag: no scrollTop writes, so the
        // native compositor and our JS cannot fight over the same offset.
        c.style.transform = 'translateY(' + (-state.dragTotal) + 'px)';
      }
      if (e.cancelable) e.preventDefault();
    }
    function onEnd() {
      if (window.__arScrollMode === 'native') return;
      if (!state.active) return;
      state.active = false;
      var c = container();
      if (c) {
        if (!state.dead) {
          var max = Math.max(0, c.scrollHeight - c.clientHeight);
          var target = state.baseTop + state.dragTotal;
          if (target < 0) target = 0;
          if (target > max) target = max;
          c.scrollTop = target;
        }
        c.style.transform = '';
        c.style.willChange = '';
      }
      if (state.dead) {
        state.samples = [];
        state.delta = 0;
        return;
      }
      var v = velocity();
      state.samples = [];
      state.delta = 0;
      fling(v);
    }
    function applyMode(doc) {
      if (!doc) return;
      var manual = window.__arScrollMode !== 'native';
      try {
        doc.documentElement.style.touchAction = manual ? 'none' : '';
        if (doc.body) doc.body.style.touchAction = manual ? 'none' : '';
        var frame = doc.defaultView && doc.defaultView.frameElement;
        if (frame && frame.style) frame.style.touchAction = manual ? 'none' : '';
      } catch (e) {}
    }
    function attach(contents) {
      var doc = contents && contents.document;
      if (!doc) return;
      applyMode(doc);
      if (doc.__arScrollBound) return;
      doc.__arScrollBound = true;
      doc.addEventListener('touchstart', onStart, { passive: true });
      doc.addEventListener('touchmove', onMove, { passive: false });
      doc.addEventListener('touchend', onEnd, { passive: true });
      doc.addEventListener('touchcancel', onEnd, { passive: true });
    }
    window.__arScrollBridge = {
      refresh: function() {
        try { rendition.getContents().forEach(attach); } catch (e) {}
      },
      applyMode: function() {
        try { rendition.getContents().forEach(function(c){ applyMode(c.document); }); } catch (e) {}
      }
    };
    window.__arScrollBridge.refresh();
    [200, 600, 1200].forEach(function(ms){
      setTimeout(function(){
        if (window.__arScrollBridge) window.__arScrollBridge.refresh();
      }, ms);
    });
    try {
      rendition.on('relocated', function(){
        setTimeout(function(){
          if (window.__arScrollBridge) window.__arScrollBridge.refresh();
        }, 80);
      });
    } catch (e) {}
    return true;
  } catch (e) { return false; }
})()
''';
    try {
      final raw = await _evalJs(script);
      return raw == true || raw == 'true';
    } catch (_) {
      return false;
    }
  }

  Future<bool> _scrollToCfi(String cfi) async {
    final script =
        '''
(function(){
  try {
    var range = rendition.getRange('$cfi');
    if (!range) return false;
    var node = range.startContainer;
    var el = node.nodeType === 1 ? node : node.parentElement;
    while (el && !/^(P|LI|H[1-6]|BLOCKQUOTE)\$/.test(el.tagName || '')) {
      el = el.parentElement;
    }
    if (!el) return false;
    el.scrollIntoView({ block: 'start', inline: 'nearest' });
    var c = rendition.manager.container;
    if (c) c.scrollTop = Math.max(0, c.scrollTop - 8);
    return true;
  } catch (e) { return false; }
})()
''';
    try {
      final raw = await _evalJs(script);
      return raw == true || raw == 'true';
    } catch (_) {
      return false;
    }
  }

  /// Returns the CFI of the first block that is actually visible at the top of
  /// the scrolled viewport. Relocated events can lag behind programmatic
  /// scrolling, which made mode switches resume at the wrong paragraph.
  Future<String?> _topVisibleCfi() async {
    const script = '''
(function(){
  try {
    var contents = rendition.getContents();
    for (var i = 0; i < contents.length; i++) {
      var ct = contents[i];
      var doc = ct.document;
      if (!doc || !doc.body) continue;
      var frame = doc.defaultView.frameElement;
      if (!frame) continue;
      var fTop = frame.getBoundingClientRect().top;
      var blocks = doc.body.querySelectorAll('p,li,h1,h2,h3,h4,h5,h6,blockquote');
      for (var j = 0; j < blocks.length; j++) {
        var r = blocks[j].getBoundingClientRect();
        if (r.height <= 0) continue;
        var absBottom = fTop + r.bottom;
        if (absBottom < 2) continue;
        if (typeof ct.cfiFromRange === 'function') {
          var range = doc.createRange();
          range.selectNodeContents(blocks[j]);
          range.collapse(true);
          var cfi = ct.cfiFromRange(range);
          if (cfi) return String(cfi);
        }
      }
    }
  } catch (e) {}
  return null;
})()
''';
    try {
      final raw = await _evalJs(script);
      if (raw is String && raw.startsWith('epubcfi')) return raw;
    } catch (_) {}
    return null;
  }

  bool _sameBlock(String a, String b) {
    String block(String cfi) {
      final colon = cfi.lastIndexOf(':');
      return colon > 0 ? cfi.substring(0, colon) : cfi;
    }

    return block(a) == block(b);
  }

  Future<void> _showScrollDiagnostics() async {
    if (_diagnosticsBusy) return;
    _diagnosticsBusy = true;
    try {
      await showDialog<void>(
        context: context,
        builder: (_) => _DiagnosticsDialog(load: _scrollDiagnostics),
      );
    } finally {
      _diagnosticsBusy = false;
    }
  }

  Future<void> _showStyleDialog() async {
    final picked = await showDialog<TranslationStyle>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('翻译风格'),
        children: [
          for (final style in TranslationStyle.all)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(style),
              child: ListTile(
                leading: Icon(
                  style.id == _style.id
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                ),
                title: Text(style.label),
                subtitle: style.instruction.trim().isEmpty
                    ? const Text('官方默认指令')
                    : Text(style.instruction),
              ),
            ),
        ],
      ),
    );
    if (picked == null || picked.id == _style.id) return;
    setState(() => _style = picked);
    await widget.repository.setTranslationStyleId(picked.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('翻译风格：${picked.label}（后续翻译使用新风格）')),
    );
  }

  Future<void> _batchTranslate() async {
    if (!_loaded || _batchStatus.value != null) return;
    if (_verticalScroll) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('连续翻译请先切换到左右翻页模式。')),
      );
      return;
    }
    final startCfi = _currentCfi;
    _batchCancel = false;
    var pages = 0;
    var blocks = 0;
    var cached = 0;
    const totalPages = 5;
    _batchStatus.value = '准备连续翻译…';
    try {
      for (var page = 0; page < totalPages && !_batchCancel; page++) {
        if (!mounted) return;
        final pageText = await _controller.extractCurrentPageText();
        final pageBlocks = const PageTextSplitter().split(
          pageText.text ?? '',
        );
        if (pageBlocks.isNotEmpty) {
          final results = await widget.translationService.translateBlocks(
            bookId: widget.book.id,
            blocks: pageBlocks,
            cfiStart: pageText.cfiRange,
            style: _style,
            onProgress: (done, total, status) {
              if (!mounted) return;
              _batchStatus.value =
                  '第 ${page + 1}/$totalPages 页 · $done/$total · $status';
            },
          );
          blocks += results.length;
          cached += results.where((result) => result.fromCache).length;
        }
        pages++;
        if (page < totalPages - 1 && !_batchCancel) {
          _controller.next();
          await Future<void>.delayed(const Duration(milliseconds: 450));
        }
      }
      if (startCfi != null && startCfi.isNotEmpty) {
        _controller.display(cfi: startCfi);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _batchCancel
                ? '已停止：处理 $pages 页、$blocks 段（其中 $cached 段来自缓存）'
                : '连续翻译完成：$pages 页、$blocks 段（其中 $cached 段来自缓存）',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('连续翻译中断：$error')),
      );
    } finally {
      if (mounted) _batchStatus.value = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_author.trim().isNotEmpty)
              Text(
                _author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '术语库',
            onPressed: _openGlossary,
            icon: const Icon(Icons.account_tree_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: '阅读设置',
            onSelected: (value) {
              if (value == 'flow') {
                unawaited(_applyFlow(!_verticalScroll));
              } else if (value == 'style') {
                unawaited(_showStyleDialog());
              } else if (value == 'batch') {
                unawaited(_batchTranslate());
              } else if (value == 'font') {
                _showFontDialog();
              } else if (value == 'cfi') {
                _showCfiDialog();
              } else if (value == 'engine') {
                unawaited(_toggleScrollEngine());
              } else if (value == 'tuning') {
                unawaited(_showScrollTuningDialog());
              } else if (value == 'diagnostics') {
                unawaited(_showScrollDiagnostics());
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'flow',
                child: Text(
                  _verticalScroll ? '切换为左右翻页' : '切换为上下滚动',
                ),
              ),
              PopupMenuItem(
                value: 'style',
                child: Text('翻译风格：${_style.label}'),
              ),
              const PopupMenuItem(value: 'batch', child: Text('连续翻译 5 页')),
              const PopupMenuItem(value: 'font', child: Text('字号')),
              const PopupMenuItem(value: 'tuning', child: Text('滚动手感')),
              const PopupMenuItem(value: 'engine', child: Text('滚动引擎')),
              const PopupMenuItem(value: 'diagnostics', child: Text('滚动诊断')),
              const PopupMenuItem(value: 'cfi', child: Text('CFI 调试信息')),
            ],
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final inline = _inline;
          final maxTop = math.max(8.0, constraints.maxHeight - 280);
          final cardTop = inline == null
              ? 0.0
              : (inline.rect.bottom + 6).clamp(8.0, maxTop);
          return Stack(
            children: [
              Positioned.fill(
                child: EpubViewer(
                  // Keep the same platform view: epub.js can switch flow at
                  // runtime, which is instant and keeps the current location.
                  // (A keyed rebuild reloads and re-parses the whole book.)

                  epubController: _controller,
                  epubSource: widget.book.source,
                  initialCfi: _pendingAnchorCfi ?? widget.book.cfi,
                  // Serve the book from the local HTTP server: epub.js then
                  // fetches chapters lazily instead of parsing megabytes passed
                  // through the JS bridge on every flow rebuild.
                  useLocalServer: true,
                  suppressNativeContextMenu: true,
                  displaySettings: EpubDisplaySettings(
                    fontSize: _fontSize.round(),
                    flow: _verticalScroll
                        ? EpubFlow.scrolled
                        : EpubFlow.paginated,
                    snap: !_verticalScroll,
                    allowScriptedContent: false,
                    theme: EpubTheme.light(),
                  ),
                  onEpubLoaded: () {
                    if (!mounted) return;
                    final startedAt = _flowSwitchStartedAt;
                    if (startedAt != null) {
                      _flowSwitchStartedAt = null;
                      debugPrint(
                        'flow switch load: '
                        '${DateTime.now().difference(startedAt).inMilliseconds} ms',
                      );
                    }
                    setState(() => _loaded = true);
                    unawaited(_installTapBridge());
                    if (_verticalScroll) {
                      unawaited(_installScrollBridge());
                    }
                    _bindDoubleTap();
                    unawaited(_applyScrollConfig(_verticalScroll));
                    final anchor = _pendingAnchorCfi;
                    unawaited(_ensureRendered(anchor));
                    final fraction = _pendingScrollFraction;
                    _pendingAnchorCfi = null;
                    _pendingScrollFraction = null;
                    if (_verticalScroll) {
                      if (fraction != null) {
                        unawaited(_applyScrollFraction(fraction, anchor));
                      } else if (anchor != null && anchor.isNotEmpty) {
                        unawaited(
                          Future<void>.delayed(
                            const Duration(milliseconds: 120),
                            () {
                              if (!mounted) return;
                              _controller.display(cfi: anchor);
                              _restoreScrolledAnchor(anchor);
                            },
                          ),
                        );
                      } else {
                        _restoreScrolledAnchor(widget.book.cfi);
                      }
                    } else if (fraction != null) {
                      // Cross-flow continuity uses the reading percentage:
                      // the two flows use different margins/line heights, so a
                      // block CFI lands on a different visual line.
                      unawaited(
                        Future<void>.delayed(
                          const Duration(milliseconds: 180),
                          () {
                            if (!mounted) return;
                            _controller.toProgressPercentage(
                              fraction.clamp(0, 1).toDouble(),
                            );
                          },
                        ),
                      );
                    } else if (anchor != null && anchor.isNotEmpty) {
                      _currentCfi = anchor;
                      unawaited(
                        Future<void>.delayed(
                          const Duration(milliseconds: 120),
                          () {
                            if (!mounted) return;
                            _controller.display(cfi: anchor);
                          },
                        ),
                      );
                    }
                  },
                  onRelocated: (location) {
                    _currentCfi = location.startCfi;
                    _currentChapterTitle = location.printedPage;
                    _progress = location.progress;
                    _progressNotifier.value = location.progress;
                    _queueSave();
                    if (_inline != null &&
                        location.startCfi != _inline!.cfi &&
                        mounted) {
                      setState(() => _inline = null);
                    }
                  },
                  onTouchDown: (x, y) => _restoreToken++,
                  onLoadError: (error) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('打开失败：${error.message}')),
                    );
                  },
                ),
              ),
              if (!_loaded)
                const Positioned.fill(
                  child: ColoredBox(
                    color: Color(0xFFF6F0E4),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              if (inline != null)
                Positioned(
                  left: 12,
                  right: 12,
                  top: cardTop,
                  child: _InlineTranslationCard(
                    translation: inline,
                    onClose: () => setState(() => _inline = null),
                    onSave: _saveInlineEdit,
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: IgnorePointer(
                  ignoring: !_showControls,
                  child: AnimatedSlide(
                    offset: _showControls ? Offset.zero : const Offset(0, 1.1),
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: AnimatedOpacity(
                      opacity: _showControls ? 1 : 0,
                      duration: const Duration(milliseconds: 140),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _progressNotifier,
                        builder: (context, progress, _) => _ReaderControls(
                          progress: progress,
                          isScrolled: _verticalScroll,
                          onPrev: () => _turnPage(false),
                          onNext: () => _turnPage(true),
                          onToggle: () => setState(() => _showControls = false),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: _showControls ? 132 : 64,
                child: ValueListenableBuilder<String?>(
                  valueListenable: _batchStatus,
                  builder: (context, status, _) {
                    if (status == null) return const SizedBox.shrink();
                    return Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(12),
                      color: const Color(0xFF2B2118),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFFF6F0E4),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                status,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xFFF6F0E4),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => _batchCancel = true,
                              child: const Text(
                                '停止',
                                style: TextStyle(color: Color(0xFFF6F0E4)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (!_showControls)
                Positioned(
                  right: 16,
                  bottom: 12,
                  child: IconButton.filledTonal(
                    tooltip: '显示控制栏',
                    onPressed: () => setState(() => _showControls = true),
                    icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  ),
                ),
            ],
          );
        },
      ),
      backgroundColor: theme.scaffoldBackgroundColor,
    );
  }
}

class _DiagnosticsDialog extends StatefulWidget {
  const _DiagnosticsDialog({required this.load});

  final Future<Map<String, dynamic>?> Function() load;

  @override
  State<_DiagnosticsDialog> createState() => _DiagnosticsDialogState();
}

class _DiagnosticsDialogState extends State<_DiagnosticsDialog> {
  late Future<Map<String, dynamic>?> _future = widget.load();
  String _latest = '';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('滚动诊断'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: FutureBuilder<Map<String, dynamic>?>(
            future: _future,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final data = snapshot.data;
              final text = snapshot.hasError
                  ? '读取失败：${snapshot.error}'
                  : data == null
                  ? '无法读取网页状态（阅读器可能尚未就绪）'
                  : const JsonEncoder.withIndent('  ').convert(data);
              _latest = text;
              return Text(
                text,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: _latest));
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('诊断信息已复制')),
            );
          },
          child: const Text('复制'),
        ),
        TextButton(
          onPressed: () => setState(() => _future = widget.load()),
          child: const Text('刷新'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}

class _InlineTranslation {
  const _InlineTranslation({
    this.id = '',
    required this.cfi,
    required this.source,
    required this.rect,
    this.target = '',
    this.loading = false,
    this.error,
    this.userEdited = false,
  });

  final String id;
  final String cfi;
  final String source;
  final Rect rect;
  final String target;
  final bool loading;
  final String? error;
  final bool userEdited;

  _InlineTranslation copyWith({
    String? target,
    bool? loading,
    String? error,
    bool? userEdited,
  }) {
    return _InlineTranslation(
      id: id,
      cfi: cfi,
      source: source,
      rect: rect,
      target: target ?? this.target,
      loading: loading ?? this.loading,
      error: error ?? this.error,
      userEdited: userEdited ?? this.userEdited,
    );
  }
}

class _InlineTranslationCard extends StatefulWidget {
  const _InlineTranslationCard({
    required this.translation,
    required this.onClose,
    required this.onSave,
  });

  final _InlineTranslation translation;
  final VoidCallback onClose;
  final ValueChanged<String> onSave;

  @override
  State<_InlineTranslationCard> createState() => _InlineTranslationCardState();
}

class _InlineTranslationCardState extends State<_InlineTranslationCard> {
  late final TextEditingController _controller;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.translation.target);
  }

  @override
  void didUpdateWidget(covariant _InlineTranslationCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && oldWidget.translation.target != widget.translation.target) {
      _controller.text = widget.translation.target;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final translation = widget.translation;
    final canEdit =
        !translation.loading &&
        translation.error == null &&
        translation.target.trim().isNotEmpty;
    return Material(
      elevation: 6,
      color: const Color(0xFFFFF8EC),
      borderRadius: BorderRadius.circular(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      translation.userEdited ? '内嵌翻译 · 已编辑' : '内嵌翻译',
                      style: theme.textTheme.labelMedium,
                    ),
                  ),
                  if (canEdit && !_editing)
                    IconButton(
                      tooltip: '编辑译文',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _editing = true),
                      icon: const Icon(Icons.edit_rounded, size: 18),
                    ),
                  IconButton(
                    tooltip: '关闭',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: translation.loading
                      ? const Padding(
                          padding: EdgeInsets.all(10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('本地模型翻译中…'),
                            ],
                          ),
                        )
                      : _editing
                      ? Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _controller,
                                minLines: 2,
                                maxLines: 6,
                                autofocus: true,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(
                                    onPressed: () => setState(() {
                                      _editing = false;
                                      _controller.text = translation.target;
                                    }),
                                    child: const Text('取消'),
                                  ),
                                  const SizedBox(width: 6),
                                  FilledButton(
                                    onPressed: () {
                                      final text = _controller.text.trim();
                                      if (text.isEmpty) return;
                                      widget.onSave(text);
                                      setState(() => _editing = false);
                                    },
                                    child: const Text('保存'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        )
                      : SelectableText(
                          translation.error == null
                              ? translation.target
                              : '翻译失败：${translation.error}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            height: 1.55,
                            color: translation.error == null
                                ? const Color(0xFF3A2A1D)
                                : theme.colorScheme.error,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderControls extends StatelessWidget {
  const _ReaderControls({
    required this.progress,
    required this.isScrolled,
    required this.onPrev,
    required this.onNext,
    required this.onToggle,
  });

  final double progress;
  final bool isScrolled;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: progress.clamp(0, 1),
              minHeight: 2,
              backgroundColor:
                  Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                if (!isScrolled)
                  IconButton(
                    onPressed: onPrev,
                    tooltip: '上一页',
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        '阅读进度 ${(progress * 100).toStringAsFixed(1)}%',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        isScrolled
                            ? '上下滚动 · 双击段落翻译'
                            : '位置已保存为 CFI · 双击段落翻译',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                if (!isScrolled)
                  IconButton(
                    onPressed: onNext,
                    tooltip: '下一页',
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                IconButton(
                  onPressed: onToggle,
                  tooltip: '隐藏控制栏',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
