/// Run in AOT. Measures synchronous producer time separately from the cost of
/// draining, flushing and closing. Host setup and output verification excluded.
library;

import 'dart:io';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart';
import 'package:parlance_journal/parlance_journal.dart';

enum Mode {
  off,
  memory,
  memoryFull,
  batch,
  batchFull,
  sync,
  syncFull,
  background,
  backgroundFull,
}

Future<(double, double, int)> measure(Mode mode, int count, int size) async {
  final dir = Directory.systemTemp.createTempSync('pl-recorder-');
  final host = Host(limits: HostLimits.light);
  final fact = host
      .participant(
        const Principal('bench'),
        vocabularies: [const WordSet.open('sample')],
      )
      .raw
      .defineFact(FactDescriptor('bench/sample.value', type: const TextType()));
  final source = host.registry.journal;
  final full = mode.name.endsWith('Full');
  final config = JournalCapture(payloadsFor: (_) => full);
  final limit = count * (size + 2048);
  final text = 'x' * size;
  MemoryJournal? ring;
  BatchJournal? background;
  final delivered = <Map<String, Object?>>[];
  JournalWriter? sync;
  try {
    switch (mode) {
      case Mode.off:
        break;
      case Mode.memory || Mode.memoryFull:
        ring = MemoryJournal(
          source,
          maxEntries: count,
          maxBytes: limit,
          capture: config,
        );
      case Mode.batch || Mode.batchFull:
        background = BatchJournal(
          source,
          write: (rows) async => delivered.addAll(rows),
          capture: config,
          maxEntries: count,
          maxBytes: limit,
        );
      case Mode.sync || Mode.syncFull:
        sync = JournalWriter(source, dir: dir, payloads: full);
      case Mode.background || Mode.backgroundFull:
        background = await AsyncJournalWriter.open(
          source,
          dir: dir,
          capture: config,
          maxEntries: count,
          maxBytes: limit,
        );
    }
    final watch = Stopwatch()..start();
    for (var i = 0; i < count; i++) {
      fact.say(text);
    }
    final hot = watch.elapsedMicroseconds / count;
    await ring?.close();
    await sync?.close();
    await background?.close();
    final drained = watch.elapsedMicroseconds / count;
    if (mode != Mode.off) {
      final entries =
          ring?.snapshot().journal.entries ??
          (delivered.isEmpty
              ? JournalReader(dir).entries()
              : delivered.map(JournalEntry.fromJson));
      var seen = 0;
      for (final item in entries.whereType<JournalFact>()) {
        if (item.payloads != full ||
            item.fact.payload != (full ? text : null)) {
          throw StateError('bad projection');
        }
        seen++;
      }
      if (seen != count || (background?.stats.dropped ?? 0) != 0) {
        throw StateError('$mode: $seen / $count');
      }
    }
    return (
      hot,
      drained,
      JournalReader(dir).files.fold<int>(0, (n, f) => n + f.lengthSync()),
    );
  } finally {
    await ring?.close();
    await sync?.close();
    await background?.close();
    await host.dispose();
    dir.deleteSync(recursive: true);
  }
}

Future<void> main() async {
  for (final (count, size) in [(1000, 64), (32, 256 << 10)]) {
    final samples = {for (final m in Mode.values) m: <(double, double, int)>[]};
    for (var round = 0; round <= 5; round++) {
      for (var i = 0; i < Mode.values.length; i++) {
        final mode = Mode.values[(i + round) % Mode.values.length];
        final result = await measure(mode, count, size);
        if (round > 0) samples[mode]!.add(result);
      }
    }
    for (final MapEntry(key: mode, value: rows) in samples.entries) {
      rows.sort((a, b) => a.$1.compareTo(b.$1));
      final hot = rows[2].$1;
      rows.sort((a, b) => a.$2.compareTo(b.$2));
      print(
        '$mode $count x $size bytes: producer=${hot.toStringAsFixed(2)} us/event, drained=${rows[2].$2.toStringAsFixed(2)} us/event, disk=${rows[2].$3} bytes',
      );
    }
  }
}
