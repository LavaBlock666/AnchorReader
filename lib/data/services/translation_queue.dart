import 'dart:async';

/// Serializes model calls. The llama.cpp engine is not safe for concurrent
/// generations, and translation blocks should be processed in reading order.
class TranslationQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() task) {
    final completer = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        completer.complete(await task());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }
}
