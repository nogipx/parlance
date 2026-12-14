import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:parlance/src/registry/registry.dart' show RawRegistry;
import 'package:parlance/tools.dart';
import 'package:test/test.dart';

import 'fixture.dart';

void main() {
  test(
    'AnyType still validates nested values and owns an immutable snapshot',
    () async {
      final r = Registry();
      addTearDown(r.dispose);
      final state = r.defineState(
        StateDescriptor('a.json', type: const AnyType()),
        by: owner,
      );
      final child = {'counter': 1};
      state.set([child]);
      child['counter'] = 2;
      final copy = (r.read('a.json') as List).single as Map;
      expect(copy['counter'], 1);
      expect(() => copy['counter'] = 3, throwsUnsupportedError);
      for (final invalid in [
        double.nan,
        Object(),
        {1: 'key'},
      ]) {
        expect(() => state.set([invalid]), throwsA(isA<TypeMismatch>()));
      }
    },
  );

  test(
    'an excluded word breaks replay without splitting a live batch',
    () async {
      final r = Registry(
        limits: HostLimits(retainWord: (word) => word != 'a.private'),
      );
      addTearDown(r.dispose);
      final state = r.defineState(
        StateDescriptor('a.public', type: const IntType()),
        by: owner,
      );
      final fact = r.defineFact(
        FactDescriptor('a.private', type: const TextType()),
        by: owner,
      );
      state.set(1);
      final before = r.seq;
      final live = r.ticks.firstWhere((t) => t.facts.isNotEmpty);
      r.batch(() {
        state.set(2);
        fact.say('secret', id: 's');
      });
      final after = r.seq;
      state.set(3);
      final batch = await live;
      expect(batch.changes.single.value, 2);
      expect(batch.facts.single.payload, 'secret');
      expect(r.recentFact('s'), isNull);
      expect(r.recent('a.private'), isEmpty);
      expect(
        await r.feed(epoch: r.epoch, since: before).first,
        isA<Snapshot>(),
      );
      expect(await r.feed(epoch: r.epoch, since: after).first, isA<Tick>());
      expect(r.read('a.public'), 3);
    },
  );

  test('history cap spans word names and removes stale ID lookups', () async {
    final r = Registry(limits: const HostLimits(historyBytes: 1024));
    addTearDown(r.dispose);
    for (var i = 0; i < 30; i++) {
      final fact = r.defineFact(
        FactDescriptor('a.f$i', type: const TextType()),
        by: owner,
      );
      fact.say('x' * 300, id: 'f$i');
      expect(r.retainedHistoryBytes, inInclusiveRange(1, 1024));
    }
    expect(r.recent('a.f0'), isEmpty);
    expect(r.recentFact('f0'), isNull);
    expect(r.recentFact('f29'), isNotNull);
    final state = r.defineState(
      StateDescriptor('a.doc', type: const TextType()),
      by: owner,
    );
    final before = r.seq;
    state.set('a' * 5000);
    expect(r.retainedHistoryBytes, lessThanOrEqualTo(1024));
    expect(r.read('a.doc'), 'a' * 5000);
    expect(r.canResumeFeed(r.epoch, before), isFalse);
  });

  test('reply pressure never silently replays side effects', () async {
    final r = Registry(
      limits: HostLimits(dedupBytes: 160, retainWord: (_) => false),
    );
    addTearDown(r.dispose);
    var ran = 0;
    r.defineCommand(
      CommandDescriptor(
        'a.write',
        callers: Callers.anyone,
        returns: const TextType(),
      ),
      (_) {
        ran++;
        return 'x' * 100;
      },
    );
    Future<CallResult<Object?>> run(String id) =>
        r.call('a.write', {}, by: user, id: id);
    expect((await run('a')).ok, isTrue);
    expect((await run('b')).ok, isTrue);
    expect((await run('a') as CallRefused).code, Refusal.unavailable);
    final conflict = await r.call('a.write', {}, by: visitor, id: 'a');
    expect((conflict as CallRefused).code, Refusal.idConflict);
    expect((await run('b')).ok, isTrue);
    expect(ran, 2);
    expect(r.callRecord('b'), isNull);
    expect(r.retainedDedupBytes, inInclusiveRange(1, 160));
    expect(
      await r.call('a.write', {'huge': 'x' * 5000}, by: user, id: 'c'),
      isA<CallRefused>(),
    );
    expect(ran, 2);
    expect((await run('b')).ok, isTrue);
    expect(ran, 2);
  });

  test('in-flight admission, late result and expiry release reservations', () {
    fakeAsync((time) {
      final r = Registry(
        limits: const HostLimits(
          dedupBytes: 24,
          dedupWindow: Duration(minutes: 1),
        ),
      );
      final finish = Completer<String>();
      var ran = 0;
      r.defineCommand(
        CommandDescriptor(
          'a.wait',
          callers: Callers.anyone,
          returns: const TextType(),
          deadline: const Duration(seconds: 1),
        ),
        (_) {
          ran++;
          return finish.future;
        },
      );
      final replies = <CallResult<Object?>>[];
      void run(String id) {
        unawaited(r.call('a.wait', {}, by: user, id: id).then(replies.add));
      }

      run('one');
      run('two');
      time.elapse(const Duration(seconds: 2));
      expect(ran, 1);
      expect(replies, contains(isA<CallRefused>()));
      expect(replies, contains(isA<CallTimedOut>()));
      finish.complete('x' * 1000);
      time.flushMicrotasks();
      expect(r.retainedDedupBytes, 0);
      run('one');
      time.flushMicrotasks();
      expect(replies.last, isA<CallRefused>());
      expect(ran, 1);
      time.elapse(const Duration(minutes: 2));
      run('one');
      time.flushMicrotasks();
      expect(ran, 2);
      expect(replies.last.ok, isTrue);
      unawaited(r.dispose());
      time.flushMicrotasks();
    });
  });
}
