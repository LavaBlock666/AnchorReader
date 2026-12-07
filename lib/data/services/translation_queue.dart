import 'dart:async';

class TranslationCancelled implements Exception {
  const TranslationCancelled();
}

class _QueuedTranslationTask<T> {
  _QueuedTranslationTask({
    required this.run,
    required this.completer,
    required this.key,
    required this.manual,
    required this.onCancelActive,
    required this.timeout,
  });

  final Future<T> Function(bool Function() isCancelled) run;
  final Completer<T> completer;
  final String? key;
  final bool manual;
  final void Function()? onCancelActive;
  final Duration? timeout;
  bool cancelled = false;

  Future<void> execute() async {
    if (cancelled) {
      if (!completer.isCompleted) {
        completer.completeError(const TranslationCancelled());
      }
      return;
    }
    try {
      final future = run(() => cancelled);
      final value =
          timeout == null ? await future : await future.timeout(timeout!);
      if (cancelled) {
        if (!completer.isCompleted) {
          completer.completeError(const TranslationCancelled());
        }
        return;
      }
      if (!completer.isCompleted) {
        completer.complete(value);
      }
    } catch (error, stackTrace) {
      if (!completer.isCompleted) {
        if (cancelled) {
          completer.completeError(const TranslationCancelled());
        } else {
          completer.completeError(error, stackTrace);
        }
      }
    }
  }
}

/// 串行执行本地模型推理（llama.cpp 非并发安全），并支持按任务键与条件中断排队中及进行中的翻译任务。
class TranslationQueue {
  final List<_QueuedTranslationTask<dynamic>> _pending = [];
  _QueuedTranslationTask<dynamic>? _active;
  bool _pumping = false;

  int get pendingCount => _pending.length;
  int get activeCount => _active == null ? 0 : 1;
  int get totalCount => pendingCount + activeCount;
  String? get activeKey => _active?.key;

  /// 丢弃所有尚未开始的任务；若 [abortActive] 为 true，同时触发当前正在推理任务的底层取消回调。
  void cancelPending({bool abortActive = false}) {
    while (_pending.isNotEmpty) {
      final task = _pending.removeAt(0);
      task.cancelled = true;
      if (!task.completer.isCompleted) {
        task.completer.completeError(const TranslationCancelled());
      }
    }
    if (abortActive) {
      final active = _active;
      if (active != null && !active.cancelled) {
        active.cancelled = true;
        active.onCancelActive?.call();
      }
    }
  }

  /// 按条件中止排队中或进行中的任务，返回本次取消的任务数量。
  int cancelWhere(
    bool Function({
      required String? key,
      required bool manual,
      required bool isActive,
    })
    predicate,
  ) {
    var count = 0;
    for (var i = _pending.length - 1; i >= 0; i--) {
      final task = _pending[i];
      if (predicate(key: task.key, manual: task.manual, isActive: false)) {
        _pending.removeAt(i);
        task.cancelled = true;
        if (!task.completer.isCompleted) {
          task.completer.completeError(const TranslationCancelled());
        }
        count++;
      }
    }
    final active = _active;
    if (active != null &&
        !active.cancelled &&
        predicate(key: active.key, manual: active.manual, isActive: true)) {
      active.cancelled = true;
      active.onCancelActive?.call();
      count++;
    }
    return count;
  }

  Future<T> run<T>(
    Future<T> Function() task, {
    Duration? timeout,
    String? key,
    bool manual = false,
    void Function()? onCancelActive,
  }) {
    return runCancellable<T>(
      (_) => task(),
      timeout: timeout,
      key: key,
      manual: manual,
      onCancelActive: onCancelActive,
    );
  }

  Future<T> runCancellable<T>(
    Future<T> Function(bool Function() isCancelled) task, {
    Duration? timeout,
    String? key,
    bool manual = false,
    void Function()? onCancelActive,
  }) {
    final entry = _QueuedTranslationTask<T>(
      run: task,
      completer: Completer<T>(),
      key: key,
      manual: manual,
      onCancelActive: onCancelActive,
      timeout: timeout,
    );
    _pending.add(entry);
    unawaited(_pump());
    return entry.completer.future;
  }

  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_pending.isNotEmpty) {
        final next = _pending.removeAt(0);
        if (next.cancelled) {
          if (!next.completer.isCompleted) {
            next.completer.completeError(const TranslationCancelled());
          }
          continue;
        }
        _active = next;
        try {
          await next.execute();
        } finally {
          if (identical(_active, next)) {
            _active = null;
          }
        }
      }
    } finally {
      _pumping = false;
      if (_pending.isNotEmpty) {
        unawaited(_pump());
      }
    }
  }
}
