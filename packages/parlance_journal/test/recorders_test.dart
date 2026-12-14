import 'dart:async';
import 'dart:io';
import 'package:parlance/tools.dart';
import 'package:parlance_journal/parlance_journal.dart';
import 'package:test/test.dart';

import 'fixtures/recorded_fact.dart';

void main() {
  late StreamController<JournalEntry> source;
  late Directory dir;
  setUp(() {
    source = StreamController<JournalEntry>.broadcast(sync: true);
    dir = Directory.systemTemp.createTempSync('recorder-');
  });
  tearDown(() async {
    await source.close();
    dir.deleteSync(recursive: true);
  });

  test(
    'disk budget rotates the current day and preserves unrelated files',
    () async {
      final other = File('${dir.path}/other')..writeAsStringSync('keep');
      final w = await AsyncJournalWriter.open(
        source.stream,
        dir: dir,
        maxDiskBytes: 1024,
        batchSize: 1,
      );
      addTearDown(w.close);
      for (var n = 1; n <= 20; n++) {
        source.add(fact(n, word: 'test.пример'));
      }
      await w.close();
      expect(w.written, 20);
      final reader = JournalReader(dir);
      expect(reader.files.single.lengthSync(), lessThanOrEqualTo(1024));
      expect(reader.entries().last.n, 20);
      expect(reader.entries().length, lessThan(20));
      expect(other.readAsStringSync(), 'keep');
    },
  );

  test('file bounds include in-flight rows, drain and report gaps', () async {
    final w = await AsyncJournalWriter.open(
      source.stream,
      dir: dir,
      maxEntries: 3,
      batchSize: 2,
    );
    addTearDown(w.close);
    for (var i = 1; i <= 5; i++) {
      source.add(fact(i));
    }
    expect(w.stats.count, 3);
    expect(w.stats.dropped, 2);
    await Future.wait([w.flush(), w.flush()]);
    expect(w.written, 3);
    expect(w.stats.bytes, 0);
    source.add(fact(6));
    await Future.wait([w.close(), w.close()]);
    final issues = <JournalIssue>[];
    final reader = JournalReader(dir, onIssue: issues.add);
    final entries = reader.entries().toList();
    expect(entries.whereType<JournalFact>().map((e) => e.n), [1, 2, 3, 6]);
    expect((entries.last as JournalDiagnostic).data['dropped'], 2);
    expect(issues, hasLength(1));
    expect(reader.files.single.readAsStringSync(), isNot(contains('secret')));
    expect(w.written, 4);
    expect(source.hasListener, isFalse);
  });

  test('UTC rotation and interval flush while idle', () async {
    final w = await AsyncJournalWriter.open(
      source.stream,
      dir: dir,
      interval: const Duration(milliseconds: 10),
      capture: JournalCapture(
        payloadsFor: (_) => true,
        redact: (row) => row..['payload'] = 'safe',
      ),
    );
    addTearDown(w.close);
    final at = DateTime.now().toUtc();
    source
      ..add(fact(1, at: at.subtract(const Duration(days: 1))))
      ..add(fact(2, at: at));
    await Future.doWhile(() async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return w.written < 2 && w.stats.errors == 0;
    }).timeout(const Duration(seconds: 3));
    expect(w.written, 2);
    final reader = JournalReader(dir);
    expect(reader.files, hasLength(2));
    expect(reader.entries().cast<JournalFact>().map((e) => e.fact.payload), [
      'safe',
      'safe',
    ]);
    await w.close();
  });

  test('write failure releases the budget and later batches recover', () async {
    final path = '${dir.path}/file';
    File(path).writeAsStringSync('blocked');
    final errors = <Object>[];
    final w = await AsyncJournalWriter.open(
      source.stream,
      dir: Directory(path),
      onError: (e, _) => errors.add(e),
    );
    addTearDown(w.close);
    source.add(fact(1));
    await w.flush();
    expect(w.stats.count, 0);
    expect(w.stats.dropped, 1);
    expect(errors, hasLength(1));
    File(path).deleteSync();
    source.add(fact(2));
    await w.close();
    expect(w.written, 1);
    expect(
      JournalReader(
        Directory(path),
      ).entries().whereType<JournalFact>().single.n,
      2,
    );
  });

  test(
    'last lost entry is visible after reopening even without a later event',
    () async {
      final writer = await AsyncJournalWriter.open(
        source.stream,
        dir: dir,
        maxEntries: 1,
      );
      source
        ..add(fact(1))
        ..add(fact(2));
      await writer.close();
      final summary = JournalReader(dir).entries().last as JournalDiagnostic;
      expect(summary.event, 'capture.summary');
      expect(summary.data['dropped'], 1);
      expect(summary.n, 0);
    },
  );
}
