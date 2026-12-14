import 'dart:async';
import 'dart:convert';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart';
import 'package:parlance_journal/parlance_journal.dart';
import 'package:test/test.dart';

import 'fixtures/recorded_fact.dart';

void main() {
  late StreamController<JournalEntry> source;
  setUp(() => source = StreamController<JournalEntry>.broadcast(sync: true));
  tearDown(() => source.close());
  test('context is detached before storage and visible to redaction', () {
    final metadata = {'version': '1'};
    final policy = JournalCapture(
      context: (_) => metadata,
      redact: (row) {
        expect(row['context'], {'version': '1'});
        return row;
      },
    );
    final result = policy.project(fact(1))!;
    metadata['version'] = '2';
    expect(result['context'], {'version': '1'});
    expect(result['payloads'], false);
  });

  test(
    'ring rolls, freezes snapshots and never retains unselected payloads',
    () async {
      final r = MemoryJournal(source.stream, maxEntries: 2, maxBytes: 4096);
      source
        ..add(fact(1, payload: 'x' * (5 << 20)))
        ..add(fact(2));
      final first = r.snapshot();
      source.add(fact(3));
      expect(r.stats.evicted, 1);
      expect(r.stats.bytes, lessThan(4096));
      expect(first.journal.entries.map((e) => e.n), [1, 2]);
      expect(
        r.snapshot(conversation: 'odd', epoch: 'run').journal.entries.single.n,
        3,
      );
      expect(r.snapshot(epoch: 'old').entries, isEmpty);
      expect(jsonEncode(first), isNot(contains('secret')));
      expect(
        () => first.entries.first['id'] = 'changed',
        throwsUnsupportedError,
      );
      await r.close();
      expect(source.hasListener, isFalse);
    },
  );

  test(
    'byte bound rejects a single oversized entry without displacing context',
    () async {
      final r = MemoryJournal(
        source.stream,
        maxBytes: 2048,
        capture: JournalCapture(payloadsFor: (_) => true),
      );
      source
        ..add(fact(1))
        ..add(fact(2, payload: 'x' * 5000));
      expect(r.stats.dropped, 1);
      expect(r.snapshot().journal.entries.single.n, 1);
      for (var i = 3; i < 15; i++) {
        source.add(fact(i, payload: 'a' * 800));
      }
      expect(r.stats.evicted, greaterThan(0));
      expect(r.stats.bytes, lessThanOrEqualTo(2048));
      await r.close();
    },
  );

  test(
    'redaction fails closed, filtering and dynamic selection precede storage',
    () async {
      var enabled = true;
      final errors = <Object>[];
      final r = MemoryJournal(
        source.stream,
        onError: (e, _) => errors.add(e),
        capture: JournalCapture(
          include: (e) => e.n != 2,
          payloadsFor: (word) => enabled && word == 'a.event',
          redact: (row) {
            if (row['n'] == 3) throw StateError('bad projection');
            if (row.containsKey('payload')) {
              row['payload'] = {'count': (row['payload'] as List).length};
            }
            return row;
          },
        ),
      );
      source
        ..add(fact(1, payload: ['secret']))
        ..add(fact(2))
        ..add(fact(3));
      enabled = false;
      source.add(fact(4));
      final snap = r.snapshot();
      expect((snap.journal.entries.first as JournalFact).fact.payload, {
        'count': 1,
      });
      expect(snap.journal.entries.last.payloads, isFalse);
      expect(jsonEncode(snap), isNot(contains('secret')));
      expect(r.stats.filtered, 1);
      expect(r.stats.dropped, 1);
      expect(r.stats.errors, 1);
      expect(errors, hasLength(1));
      await r.close();
    },
  );

  test('exception and refusal descriptions are omitted by default', () async {
    final r = MemoryJournal(source.stream);
    final now = DateTime.now();
    source.add(
      JournalEnd(
        CallRecord(
          id: 'x',
          command: 'a.test',
          params: {'secret': 1},
          cause: const Cause(Principal.system),
          result: CallFailed('secret'),
          replyResult: const CallRefused(Refusal.denied, 'secret'),
          started: now,
          finished: now,
        ),
        epoch: 'run',
        n: 1,
      ),
    );
    expect(jsonEncode(r.snapshot()), isNot(contains('secret')));
    expect(r.snapshot().journal.entries.single, isA<JournalEnd>());
    await r.close();
  });

  test('real host to portable recorder, JSONL and back', () async {
    final host = Host(limits: HostLimits.light);
    addTearDown(host.dispose);
    final owner = host
        .participant(
          const Principal('bench'),
          vocabularies: [const WordSet.open('sample')],
        )
        .raw;
    final event = owner.defineFact(
      FactDescriptor('bench/sample.value', type: const TextType()),
    );
    final memory = MemoryJournal(host.registry.journal);
    final out = StringBuffer();
    final writer = BatchJournal(
      host.registry.journal,
      batchSize: 2,
      write: (rows) async {
        for (final row in rows) {
          out.writeln(jsonEncode(row));
        }
      },
    );
    event.say('x' * (1 << 20));
    event.say('secret');
    expect(out.isEmpty, isTrue);
    await writer.close();
    await memory.close();
    expect(writer.stats.dropped, 0);
    final entries = Journal.parse(
      out.toString(),
    ).entries.whereType<JournalFact>();
    expect(entries, hasLength(2));
    expect(entries.first.payloads, isFalse);
    expect(out.length, lessThan(5000));
    expect(
      memory.snapshot().journal.entries.map((e) => e.n),
      Journal.parse(out.toString()).entries.map((e) => e.n),
    );
  });

  test(
    'slow sink has one bounded batch in flight and releases on failure',
    () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      final batches = <List<int>>[];
      final writer = BatchJournal(
        source.stream,
        maxEntries: 3,
        batchSize: 2,
        write: (rows) async {
          batches.add([for (final row in rows) row['n']! as int]);
          if (batches.length == 1) {
            started.complete();
            await gate.future;
            throw StateError('offline');
          }
        },
      );
      source
        ..add(fact(1))
        ..add(fact(2));
      await started.future.timeout(const Duration(seconds: 3));
      source
        ..add(fact(3))
        ..add(fact(4));
      expect(writer.stats.count, 3);
      expect(writer.stats.dropped, 1);
      expect(batches, hasLength(1));
      gate.complete();
      await writer.close();
      expect(batches, [
        [1, 2],
        [3],
      ]);
      expect(writer.stats.errors, 1);
      expect(writer.stats.dropped, 3);
      expect(writer.written, 1);
      expect(writer.stats.bytes, 0);
    },
  );

  test('async sink rejects oversize without blocking later delivery', () async {
    final numbers = <int>[];
    final r = BatchJournal(
      source.stream,
      maxBytes: 2048,
      capture: JournalCapture(payloadsFor: (_) => true),
      write: (rows) async {
        numbers.addAll(rows.map((e) => e['n']! as int));
      },
    );
    source
      ..add(fact(1, payload: 'x' * 5000))
      ..add(fact(2));
    await r.close();
    expect(numbers, [2]);
    expect(r.stats.dropped, 1);
    expect(r.stats.count, 0);
  });
}
