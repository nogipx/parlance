import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:parlance/tools.dart';

import 'batch.dart';
import 'capture.dart';
import 'files.dart';

/// Best-effort JSONL recording. Give each active writer its own directory.
/// Projection runs with the producer. Encoding, rotation, file writes and
/// flushes run in one worker. Only one batch may be in flight.
final class AsyncJournalWriter extends BatchJournal {
  AsyncJournalWriter._(
    super.source,
    _FileWorker worker, {
    required super.capture,
    required super.maxEntries,
    required super.maxBytes,
    required super.batchSize,
    required super.interval,
    super.onError,
  }) : super(write: worker.write, onClose: worker.finish);

  /// Starts listening after the worker handshake. When full, drop new
  /// entries. Existing entries retain their original order.
  static Future<AsyncJournalWriter> open(
    Stream<JournalEntry> source, {
    required Directory dir,
    JournalCapture capture = const JournalCapture(),
    int maxEntries = 2000,
    int maxBytes = 2 << 20,
    int batchSize = 64,
    Duration interval = const Duration(milliseconds: 200),
    int? maxDiskBytes,
    Duration keep = const Duration(days: 30),
    void Function(Object, StackTrace)? onError,
  }) async {
    if ((maxDiskBytes != null && maxDiskBytes < 1) ||
        batchSize < 1 ||
        interval.isNegative ||
        keep.isNegative) {
      throw ArgumentError('Invalid recording schedule');
    }
    final writer = _FileWorker();
    try {
      writer._worker = await Isolate.spawn(
        _record,
        (writer._port.sendPort, dir.absolute.path, keep, maxDiskBytes),
        onExit: writer._port.sendPort,
        onError: writer._port.sendPort,
        debugName: 'parlance-journal',
      );
      writer._send = await writer._receive() as SendPort;
      return AsyncJournalWriter._(
        source,
        writer,
        capture: capture,
        maxEntries: maxEntries,
        maxBytes: maxBytes,
        batchSize: batchSize,
        interval: interval,
        onError: onError,
      );
    } catch (_) {
      writer._worker?.kill(priority: Isolate.immediate);
      writer._port.close();
      rethrow;
    }
  }
}

final class _FileWorker {
  bool _dead = false;
  final _port = ReceivePort();
  late final _messages = StreamIterator<dynamic>(_port);
  Isolate? _worker;
  late final SendPort _send;
  Future<Object> _receive() async {
    if (_dead ||
        !await _messages.moveNext() ||
        _messages.current == null ||
        _messages.current is List) {
      _dead = true;
      throw StateError('Journal worker exited without acknowledgement');
    }
    return _messages.current as Object;
  }

  Future<void> write(List<Map<String, Object?>> batch) async {
    if (_dead) throw StateError('Journal worker unavailable');
    _send.send(batch);
    final reply = await _receive();
    if (reply != true) throw FileSystemException(reply.toString());
  }

  Future<void> finish(CaptureStats stats) async {
    try {
      if (stats.dropped > 0 || stats.errors > 0 || stats.filtered > 0) {
        final id = newId();
        await write([
          JournalDiagnostic(
            id: id,
            word: 'parlance.capture',
            cause: const Cause(Principal.system),
            at: DateTime.now().toUtc(),
            event: 'capture.summary',
            data: stats.toJson(),
            epoch: id,
            n: 0,
          ).toJson(),
        ]);
      }
    } finally {
      _worker?.kill(priority: Isolate.immediate);
      _port.close();
      await _messages.cancel();
    }
  }
}

void _record((SendPort, String, Duration, int?) args) async {
  final (reply, path, keep, limit) = args;
  final port = ReceivePort();
  final dir = Directory(path);
  String? pruned;
  final sizes = <String, int>{};
  var total = 0;
  reply.send(port.sendPort);
  await for (final message in port) {
    try {
      final rows = message as List<Map<String, Object?>>;
      final today = dayOf(DateTime.now());
      if (pruned != today) {
        sizes.clear();
        final oldest = dayOf(DateTime.now().subtract(keep));
        for (final (day, file) in journalFiles(dir)) {
          if (day.compareTo(oldest) < 0) {
            file.deleteSync();
          } else if (limit != null) {
            sizes[day] = file.lengthSync();
          }
        }
        total = sizes.values.fold<int>(0, (a, b) => a + b);
        pruned = today;
      }
      var index = 0;
      String day(Map<String, Object?> row) =>
          dayOf(DateTime.parse((row['at'] ?? row['started'])! as String));
      while (index < rows.length) {
        final current = day(rows[index]);
        final lines = StringBuffer();
        do {
          lines.writeln(jsonEncode(rows[index++]));
        } while (index < rows.length && day(rows[index]) == current);
        final target = File('${dir.path}/${fileOfDay(current)}');
        final data = utf8.encode(lines.toString());
        if (limit != null) {
          if (data.length > limit) {
            throw StateError('Batch exceeds disk budget');
          }
          // Leave one byte for terminating an interrupted line on reopen.
          while (total + data.length + (sizes.containsKey(current) ? 1 : 0) >
              limit) {
            final day = sizes.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
            File('${dir.path}/${fileOfDay(day)}').deleteSync();
            total -= sizes.remove(day)!;
          }
        }
        final file = openJournalFile(target);
        try {
          file.writeFromSync(data);
          if (limit != null) {
            final size = file.lengthSync();
            total += size - (sizes[current] ?? 0);
            sizes[current] = size;
          }
          file.flushSync();
        } finally {
          file.closeSync();
        }
      }
      reply.send(true);
    } catch (e) {
      pruned = null;
      reply.send(e.toString());
    }
  }
}
