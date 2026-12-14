import 'dart:async';
import 'package:parlance/tools.dart';

import 'capture.dart';

/// Delivers one ordered batch at a time to an application-owned sink on
/// any platform. The returned future acknowledges the entire batch.
/// Use asynchronous I/O or a web worker for expensive work in the browser.
base class BatchJournal {
  BatchJournal(
    Stream<JournalEntry> source, {
    required Future<void> Function(List<Map<String, Object?>> rows) write,
    Future<void> Function(CaptureStats stats)? onClose,
    JournalCapture capture = const JournalCapture(),
    int maxEntries = 2000,
    int maxBytes = 2 << 20,
    int batchSize = 64,
    Duration interval = const Duration(milliseconds: 200),
    void Function(Object, StackTrace)? onError,
  }) : _queue = CaptureQueue(maxEntries, maxBytes, capture, onError),
       _write = write,
       _onClose = onClose,
       _batchSize = batchSize,
       _interval = interval {
    if (batchSize < 1 || interval.isNegative) {
      throw ArgumentError('Invalid recording schedule');
    }
    _sub = source.listen(
      _add,
      onError: _queue.error,
      onDone: () => unawaited(close()),
    );
  }
  final Future<void> Function(List<Map<String, Object?>> rows) _write;
  final Future<void> Function(CaptureStats stats)? _onClose;
  final CaptureQueue _queue;
  final int _batchSize;
  final Duration _interval;
  late final StreamSubscription<JournalEntry> _sub;
  Timer? _timer;
  Future<void>? _pending, _closing;
  int _settled = 0, _written = 0;
  bool _immediate = false;

  /// Counts and estimated bytes include the unacknowledged batch.
  CaptureStats get stats => _queue.stats;

  /// Entries in batches acknowledged by the sink.
  int get written => _written;

  void _add(JournalEntry entry) {
    if (_queue.add(entry, overwrite: false)) _schedule();
  }

  void _schedule() {
    if (_pending != null || _queue.rows.isEmpty || _closing != null) return;
    if (_queue.rows.length >= _batchSize && !_immediate) {
      _timer?.cancel();
      _immediate = true;
      _timer = Timer(Duration.zero, () => unawaited(_start()));
    } else {
      _timer ??= Timer(_interval, () => unawaited(_start()));
    }
  }

  Future<void> _start() {
    _timer?.cancel();
    _timer = null;
    _immediate = false;
    return _pending ??= Future<void>.microtask(_batch).whenComplete(() {
      _pending = null;
      _schedule();
    });
  }

  Future<void> _batch() async {
    final batch = <Map<String, Object?>>[];
    var bytes = 0;
    while (batch.length < _batchSize && _queue.rows.isNotEmpty) {
      final row = _queue.rows.removeFirst();
      bytes += row.bytes;
      batch.add(row.json);
    }
    var success = false;
    try {
      await _write(List.unmodifiable(batch));
      success = true;
      _written += batch.length;
    } catch (error, stack) {
      _queue.error(error, stack);
    } finally {
      _settled += batch.length;
      _queue.release(batch.length, bytes, lost: !success);
    }
  }

  /// Wait until entries accepted before this call have either been flushed
  /// or reported lost. Failed batches are never replayed automatically.
  Future<void> flush() async {
    final through = stats.accepted;
    while (_settled < through) {
      await _start();
    }
  }

  /// Stop admission and drain. Inspect [stats] for drops and failures.
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _timer?.cancel();
    try {
      await _sub.cancel();
    } finally {
      try {
        await flush();
      } finally {
        try {
          await _onClose?.call(stats);
        } catch (e, st) {
          _queue.error(e, st);
        }
      }
    }
  }
}
