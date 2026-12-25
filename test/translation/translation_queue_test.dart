import 'dart:async';

import 'package:anchor_reader/data/services/translation/translation_queue.dart';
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

  test('cancelWhere aborts distant active and stale pending tasks while preserving manual tasks', () async {
    final queue = TranslationQueue();
    final started = Completer<void>();
    final abortGate = Completer<void>();
    var abortCallbackCount = 0;

    final activeFarAuto = queue.runCancellable<String>(
      (isCancelled) async {
        started.complete();
        await abortGate.future;
        if (isCancelled()) throw const TranslationCancelled();
        return 'done-far';
      },
      key: 'canvas:0:1',
      manual: false,
      onCancelActive: () {
        abortCallbackCount++;
        if (!abortGate.isCompleted) abortGate.complete();
      },
    );

    final pendingStaleAuto = queue.run<String>(
      () async => 'stale',
      key: 'canvas:0:2',
      manual: false,
    );
    final pendingManual = queue.run<String>(
      () async => 'manual-ok',
      key: 'canvas:0:5',
      manual: true,
    );
    final pendingNearAuto = queue.run<String>(
      () async => 'near-ok',
      key: 'canvas:0:10',
      manual: false,
    );

    final activeCheck =
        expectLater(activeFarAuto, throwsA(isA<TranslationCancelled>()));
    final staleCheck =
        expectLater(pendingStaleAuto, throwsA(isA<TranslationCancelled>()));

    await started.future;
    final cancelled = queue.cancelWhere(
      ({required key, required manual, required isActive}) =>
          !manual && (key == 'canvas:0:1' || key == 'canvas:0:2'),
    );

    expect(cancelled, 2);
    expect(abortCallbackCount, 1);
    await activeCheck;
    await staleCheck;
    expect(await pendingManual, 'manual-ok');
    expect(await pendingNearAuto, 'near-ok');
  });

  test('cancelPending(abortActive: true) cancels active and all pending tasks', () async {
    final queue = TranslationQueue();
    final started = Completer<void>();
    final abortGate = Completer<void>();

    final active = queue.runCancellable<void>(
      (isCancelled) async {
        started.complete();
        await abortGate.future;
        if (isCancelled()) throw const TranslationCancelled();
      },
      onCancelActive: () {
        if (!abortGate.isCompleted) abortGate.complete();
      },
    );
    final queued = queue.run(() async {});

    final activeCheck = expectLater(active, throwsA(isA<TranslationCancelled>()));
    final queuedCheck = expectLater(queued, throwsA(isA<TranslationCancelled>()));

    await started.future;
    queue.cancelPending(abortActive: true);

    await activeCheck;
    await queuedCheck;
  });
}
