import 'package:anchor_reader/data/services/translation_queue.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('runs tasks in submission order and survives errors', () async {
    final queue = TranslationQueue();
    final log = <int>[];

    final first = queue.run(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      log.add(1);
      return 1;
    });
    final second = queue.run(() async {
      log.add(2);
      throw StateError('boom');
    });
    final third = queue.run(() async {
      log.add(3);
      return 3;
    });

    expect(await first, 1);
    await expectLater(second, throwsStateError);
    expect(await third, 3);
    expect(log, [1, 2, 3]);
  });
}
