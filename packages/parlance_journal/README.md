# parlance_journal

Parlance supplies a live stream while a listener is attached. The application
chooses what survives a restart and where it goes. Queries and individual
stream elements do not enter this journal. Recording starts at subscription.

## Choose a recorder

| Recorder | Platforms | Delivery |
| --- | --- | --- |
| No listener | All | No journal entries constructed |
| `MemoryJournal` | VM, JS, Wasm | Recent context in a bounded ring |
| `BatchJournal` | VM, JS, Wasm | One ordered batch at a time to an application callback |
| `AsyncJournalWriter` | Native VM | JSONL encoded, appended and flushed by one worker isolate |
| `JournalWriter` | Native VM | Synchronous append on the producer isolate |

Import `package:parlance_journal/parlance_journal.dart` on all platforms.
The web build excludes the file APIs, `dart:io` and `dart:isolate`.
`journal.dart` always exposes only the portable API.

## Crash context

```dart
import 'dart:convert';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart' show HostRegistry;
import 'package:parlance_journal/parlance_journal.dart';

final host = Host();
final ring = MemoryJournal(host.registry.journal);

String incident(String epoch, String conversation) =>
    jsonEncode(ring.snapshot(epoch: epoch, conversation: conversation));
```

A snapshot owns its entries. Use `snapshot.journal` to explore a conversation
locally, or attach the JSON to an incident after checking the data policy.
The counters cover the whole recording, including overwritten entries.
The ring evicts oldest first and drops an oversized entry without displacing
the previous context. A process crash loses the ring. Call `await ring.close()`
to detach. Existing snapshots remain valid.

## Application-owned persistence

```dart
BatchJournal record(Host host,
    Future<void> Function(List<Map<String, Object?>>) saveBatch) {
  return BatchJournal(host.registry.journal,
    write: saveBatch,
    batchSize: 64,
    interval: const Duration(milliseconds: 200),
    maxEntries: 2000,
    maxBytes: 2 << 20,
  );
}
```

In a browser, complete the callback after an IndexedDB transaction or a
worker acknowledgement. A timer defers work on the same event loop. Move
expensive computation into a Web Worker if needed. The library sends nothing
over the network. A hung callback stalls draining, so set a deadline in the
application. Do not await the recorder's own flush or close inside its callback.

The ring and batch recorders default to 2,000 entries and 2 MiB of estimated
JSON weight. The file worker uses the same batch queue. The limits include
the single in-flight batch. They exclude serialization buffers and copies
owned by the sink. Saturation drops new arrivals. A failed batch counts as
unacknowledged in full, even if a partial write reached storage. No automatic
retry occurs. Inspect `stats.dropped`, `stats.errors`, `stats.filtered`,
`stats.evicted` and `written`. Supply `onError` to handle exceptions.
`flush()` waits for previously accepted rows to be acknowledged or reported
lost. `close()` stops intake and drains. A killed process or browser tab can
lose outstanding rows. Use a transaction in the application for durable
business records.

## Capture policy

New recorders omit payloads and mask failure and refusal text by default.
IDs, keys, actor names and diagnostic fields can still identify people.
Review them before exporting. A capture policy runs on the producer.
Only request values you need. A failed projection drops the entry.

```dart
final until = DateTime.now().add(const Duration(minutes: 5));
final policy = JournalCapture(
  include: (entry) => entry.word != 'house/clip.preview',
  payloadsFor: (word) =>
      word == 'house/clip.list' && DateTime.now().isBefore(until),
  redact: (row) {
    final payload = row['payload'];
    if (payload is List) row['payload'] = {'count': payload.length};
    return row;
  },
);
```

Use `context: (entry) => {'build': buildId}` in `JournalCapture` to label
rows. The recorder freezes the context before calling `redact`. Read it from
the snapshot or raw JSON. Typed journal replay ignores this extension.

Pass `capture: policy` to the ring, the batch recorder or the async writer.
Preserve kind, epoch, sequence and a readable entry shape. For a custom
recorder call `policy.project(entry)` directly. Filtered entries leave
intentional sequence gaps.

## Native files

Use `await AsyncJournalWriter.open(host.registry.journal, dir: directory)`.
Give each writer a dedicated directory. Files rotate by UTC day and the
default retention is 30 days. Each acknowledged batch has completed a file
flush. A graceful close after loss or filtering attempts to append a
`capture.summary` diagnostic with sequence zero. The summary itself may fail
if the disk remains unavailable. Monitor the counters independently.

### Synchronous writer

The writer appends JSON lines to one file per UTC day. By default it schedules
a flush within 200 ms and flushes on rotation and close. A machine crash can
lose unflushed data. Monitor `writeErrors` and supply `onError` to handle
write failures. The reader skips unknown entry kinds and reports them through
`onUnknown` or the developer log. It can still read familiar entries from a
newer build.

- `JournalWriter(registry.journal, dir: directory)` writes the stream; close it
  when capture ends. `payloads: false` omits native values before serialization.
  For selective capture pass `payloadsFor: (word) => word != 'house/clip.body'`.
  This filter can only remove payloads. Each affected entry carries
  `payloads: false`. Error text and diagnostic metadata can still be present.
  Immediate delivery bypasses the paused listener budget (64 entries, 4 MiB).
  Full capture still serializes and writes synchronously on the calling isolate.
  Choose metadata capture for high-frequency large documents.
- Capture controls state when recording was active and whether values were
  omitted. `onIssue` reports malformed input and sequence gaps.
- `of`, `pathTo`, `conversation` and `tree` accept `epoch` and reject ambiguous
  cross-epoch IDs. Trees include stream lifecycle and admission decisions.
- `history(state, key: key)` finds bounded recorded state history across
  conversations. Runtime retention and file retention are independent.
- Usage in code: the package's tests under `test/` read journals written the
  way a host writes them.
- Not frozen before `package:parlance` 1.0: what it shows may still change.

## Verification

Run `fvm dart test` on the VM. For the browser run
`fvm dart test -p chrome -c dart2js test/portable_test.dart` and repeat with
`dart2wasm`. For native measurements compile
`fvm dart compile exe benchmark/recorders.dart -o /tmp/parlance-recorders`
and run the binary. The benchmark reports median producer and drained time
per event over five rotated rounds after warmup. It reuses synthetic ASCII
strings and checks recorded counts and values. The portable batch sink stores
rows in a list. Startup and verification are outside the measured interval.

The optional native `maxDiskBytes` quota counts UTF-8 bytes in journal files
in a dedicated directory. When appending, the worker removes whole days,
oldest first, including the current file if necessary. A batch for one day
that cannot fit on its own fails. Quota eviction is retention, separate from
the delivery counters. Use a single writer per directory.
