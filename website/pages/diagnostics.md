# Trace a change

The kitchen light is on. Which participant wrote the value, and who requested it? Ask the host for the change and its causal trail.

## Inspect the state

In the [lamp example](quickstart.md), import `package:parlance/tools.dart` with `show HostRegistry`. Add this block after the successful command and before disposing the host.

```dart
final address = WordAddress(kitchen, LampState.on.name);
final why = host.registry.explain(address.toString());
final change = why.change;
if (change != null) {
  print(change.cause.by);
  print(change.cause.originOf(change.state));
}
for (final entry in why.trail) {
  print('${entry.kind} ${entry.word}');
}
```

The writer is the lamp owner. The originating call belongs to Ann. Writes made inside a handler follow the call automatically, including after an await. For a keyed value, pass its key to `explain`.

## Read incomplete evidence

A trail can include commands, facts, state changes and streams. A gap means part of the evidence is unavailable. A missing payload can mean recording was disabled. Avoid interpreting either as a known null value.

The registry retains bounded history. If you need a record beyond the host lifetime, attach [parlance_journal](https://pub.dev/packages/parlance_journal) before the work starts. Decide which values belong in the recording.

## Inspect a running application

For a host connected via `CollectorHost`, launch Parlance Console on macOS. With the [HTTP collector in this checkout](https://github.com/nogipx/parlance/tree/main/packages/parlance_mcp), point your MCP client to `http://127.0.0.1:9501/mcp` and configure the local bearer token from `~/.parlance/mcp-token`. Keep the token out of source control.

Use `hosts` to find the connected application and its tool prefix. Use its `targets` and `describe` tools to find the full state address. Ask `why` for that state, or pass a call ID to inspect a request the participant made or served. The separate device WebSocket defaults to port 9500.
