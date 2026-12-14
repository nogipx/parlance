# parlance_journal

**A registry's journal kept where it lasts: JSON lines, a file a day.**

[parlance](https://pub.dev/packages/parlance) keeps a record of who asked,
whether they were allowed, and why the world is as it is now. This package
reads that record back after the fact: as **conversations** (a call and
everything it led to, including how it ended), as **traces**, and as the
**links** between what happened and what it caused.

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
