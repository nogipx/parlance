# Trace a pin

The pin moved while nobody touched the board. Find out who requested the change and which user action started it.

## Reproduce the write

From `examples/field_notes`, run the Dart VM example. Each run creates a fresh session and a temporary journal directory.

```bash
fvm dart run bin/trace.dart
```

[trace.dart](https://github.com/nogipx/parlance/blob/main/examples/field_notes/bin/trace.dart) waits for the pin and asks the host about the state address.

```dart
final address = WordAddress(board, BoardState.pinned.name);
final why = host.registry.explain(address.toString());
for (final entry in why.trail) {
  print('${entry.kind} ${entry.word} by ${entry.cause.by}');
}
```

Read the trail from the immediate cause back to the original request.

| Word | Actor | Why it appears |
|---|---|---|
| `module/board/board.pin` | `rule/pin` | The rule requested the change |
| `module/notes/notes.added` | Notebook owner | This fact triggered the rule |
| `module/notes/notes.add` | `user/local` | The editor submitted the note |

For a missing pin, first check whether the save succeeded, then whether the fact appeared. If it did, inspect `links.problems`, the rule’s permissions and the board’s refusal reason.

## Keep a recording

```dart
final writer = JournalWriter(
  host.registry.journal,
  dir: directory,
  payloads: false,
);
```

The example attaches the writer before the action, closes it before reading, checks `writeErrors` and prints the entry count and directory. Open that recording in [Parlance Console](https://github.com/nogipx/parlance/tree/main/apps/parlance_console) for playback. Payloads are disabled. Treat the remaining addresses, identities and timing as potentially sensitive.

## Inspect the live host

Start the local Console collector, then keep the VM running with the following command.

```bash
fvm dart run bin/trace.dart --console
```

The app connects to `ws://127.0.0.1:9500` after the pin changes. Its diagnostics principal has read access to `module/board/board.pinned`. Look for `n1`. Use the local trail above for the full chain.

For an MCP agent, configure the [collector endpoint](https://github.com/nogipx/parlance/tree/main/packages/parlance_mcp) at `http://127.0.0.1:9501/mcp` with the bearer token from `$HOME/.parlance/mcp-token`. Keep that credential private. Call `hosts` to find Field Notes, then use its prefixed `read` and `why` tools within the granted visibility. Press Enter in the terminal to disconnect and finish the recording.
