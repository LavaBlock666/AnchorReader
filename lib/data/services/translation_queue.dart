import 'dart:async';

class TranslationCancelled implements Exception {
  const TranslationCancelled();
}

/// Serializes model calls. The llama.cpp engine is not safe for concurrent
/// generations, and translation blocks should be processed in reading order.
class TranslationQueue {
  Future<void> _tail = Future<void>.value();
  int _epoch = 0;

  /// 丢弃尚未开始的任务；正在执行的一次生成无法中断，但后续排队任务会立即返回取消。
  void cancelPending() {
    _epoch++;
  }

  Future<T> run<T>(Future<T> Function() task, {Duration? timeout}) {
    final completer = Completer<T>();
    final epoch = _epoch;
    _tail = _tail.then((_) async {
      if (epoch != _epoch) {
        completer.completeError(const TranslationCancelled());
        return;
      }
      try {
        final future = task();
        final value = timeout == null ? await future : await future.timeout(timeout);
        completer.complete(value);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}
