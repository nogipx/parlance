import 'dart:async';
import 'dart:collection';

import 'package:parlance/tools.dart';

import 'journal.dart';

/// Projection shared by the memory and background recorders.
/// Callbacks run synchronously. Keep them fast and free of registry writes.
final class JournalCapture {
  const JournalCapture({
    this.include,
    this.payloadsFor,
    this.redact,
    this.context,
    this.errorText = false,
  });

  /// Skip entire entries before accessing any values.
  final bool Function(JournalEntry entry)? include;

  /// Include values only for explicitly selected words. May change over time.
  final bool Function(String word)? payloadsFor;

  /// Optional host metadata stored under the JSON key "context". The journal
  /// reader ignores this extension. Redaction also sees these fields.
  final Map<String, Object?> Function(JournalEntry entry)? context;

  /// Rewrite the projected JSON before retention. Return a valid entry of
  /// the same kind. Throwing discards this entry, never the unredacted input.
  final Map<String, Object?> Function(Map<String, Object?> json)? redact;

  /// Include exception messages and refusal reasons. IDs, words, keys and
  /// diagnostic details may also be sensitive and need application redaction.
  final bool errorText;

  /// Project a journal entry for a custom sink. Null indicates filtering.
  Map<String, Object?>? project(JournalEntry entry) {
    if (!(include?.call(entry) ?? true)) return null;
    final row = entry.toJson(
      payloads: entry.payloads && (payloadsFor?.call(entry.word) ?? false),
    );
    if (!errorText && entry is JournalEnd) {
      for (final key in const ['result', 'replyResult']) {
        final value = row[key];
        if (value is Map<String, Object?>) {
          if (value.containsKey('failed')) value['failed'] = '[redacted]';
          if (value.containsKey('reason')) value['reason'] = '[redacted]';
        }
      }
    }
    final annotate = context;
    if (annotate != null) row['context'] = freezeJson(annotate(entry));
    final transform = redact;
    if (transform == null) {
      return row['payloads'] == false
          ? row
          : freezeJson(row)! as Map<String, Object?>;
    }
    final copy = freezeJson(transform(row))! as Map<String, Object?>;
    final checked = JournalEntry.fromJson(copy);
    if (checked.kind != entry.kind ||
        checked.epoch != entry.epoch ||
        checked.n != entry.n) {
      throw const FormatException('Redaction changed journal identity');
    }
    return copy;
  }
}

/// Data detached from the source stream. No native command or state objects
/// are retained. The weight is a JSON estimate, not allocated heap size.
typedef CapturedRow = ({Map<String, Object?> json, int bytes});

/// Shared accounting for bounded recording. Counters are cumulative.
final class CaptureStats {
  int _filtered = 0, _dropped = 0, _errors = 0, _evicted = 0, _accepted = 0;
  int _bytes = 0, _count = 0;
  int get filtered => _filtered;
  int get dropped => _dropped;
  int get errors => _errors;
  int get evicted => _evicted;
  int get accepted => _accepted;
  int get bytes => _bytes;
  int get count => _count;

  Map<String, int> toJson() => {
    'accepted': accepted,
    'filtered': filtered,
    'dropped': dropped,
    'errors': errors,
    'evicted': evicted,
    'bytes': bytes,
    'count': count,
  };
}

/// The file writer keeps a batch charged until its acknowledgement.
final class CaptureQueue {
  CaptureQueue(this.maxEntries, this.maxBytes, this.capture, this.onError) {
    if (maxEntries < 1 || maxBytes < 1) {
      throw ArgumentError('Expected positive recording limits');
    }
  }
  final int maxEntries, maxBytes;
  final JournalCapture capture;
  final void Function(Object, StackTrace)? onError;
  final stats = CaptureStats();
  final rows = ListQueue<CapturedRow>();

  void error(Object error, StackTrace stack) {
    stats._errors++;
    onError?.call(error, stack);
  }

  bool add(JournalEntry event, {required bool overwrite}) {
    if (!overwrite && stats.count >= maxEntries) {
      stats._dropped++;
      return false;
    }
    try {
      final json = capture.project(event);
      if (json == null) {
        stats._filtered++;
        return false;
      }
      final bytes = jsonWeight(json);
      if (bytes > maxBytes || (!overwrite && stats.bytes + bytes > maxBytes)) {
        stats._dropped++;
        return false;
      }
      while (stats.count >= maxEntries || stats.bytes + bytes > maxBytes) {
        release(1, rows.removeFirst().bytes);
        stats._evicted++;
      }
      rows.add((json: json, bytes: bytes));
      stats._bytes += bytes;
      stats._count++;
      stats._accepted++;
      return true;
    } catch (e, st) {
      stats._dropped++;
      error(e, st);
      return false;
    }
  }

  void release(int count, int bytes, {bool lost = false}) {
    stats._count -= count;
    stats._bytes -= bytes;
    if (lost) stats._dropped += count;
  }
}

/// A stable, exportable view of retained events. Counters cover the entire
/// recorder, even when the snapshot selects a single conversation.
final class JournalSnapshot {
  JournalSnapshot._(this.entries, this.stats);
  final List<Map<String, Object?>> entries;
  final Map<String, int> stats;
  Journal get journal => Journal(entries.map(JournalEntry.fromJson));
  Map<String, Object?> toJson() => {'stats': stats, 'entries': entries};
}

/// Rolling, bounded crash context. A process crash loses this buffer.
final class MemoryJournal {
  MemoryJournal(
    Stream<JournalEntry> source, {
    int maxEntries = 2000,
    int maxBytes = 2 << 20,
    JournalCapture capture = const JournalCapture(),
    void Function(Object, StackTrace)? onError,
  }) : _queue = CaptureQueue(maxEntries, maxBytes, capture, onError) {
    _subscription = source.listen(
      (e) => _queue.add(e, overwrite: true),
      onError: _queue.error,
    );
  }

  final CaptureQueue _queue;
  late final StreamSubscription<JournalEntry> _subscription;
  CaptureStats get stats => _queue.stats;

  /// Freeze only at export time. New events cannot modify a previous report.
  JournalSnapshot snapshot({String? conversation, String? epoch}) =>
      JournalSnapshot._(
        List.unmodifiable([
          for (final row in _queue.rows)
            if ((conversation == null ||
                    row.json['conversation'] == conversation) &&
                (epoch == null || row.json['epoch'] == epoch))
              freezeJson(row.json)! as Map<String, Object?>,
        ]),
        Map.unmodifiable(stats.toJson()),
      );

  /// Stop recording. Snapshots remain available.
  Future<void> close() => _subscription.cancel();
}
