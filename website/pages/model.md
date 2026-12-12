# Adapt a model

The notebook can change while the screen is closed. Make an import visible to readers without accidentally triggering the auto-pin rule.

## Keep one source of truth

In [notebook.dart](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/notebook.dart), `Notebook` owns the entries. Appending returns an ID and sends a change notification. Its snapshot is an immutable list of records. A database-backed model could expose the same pair of a current snapshot and an invalidation stream.

`NotesAdapter` extends the generated `NotesOwnerBase`. Its constructor connects those two pieces.

```dart
follow(pull: _publish, on: model.changes);
```

```dart
void _publish() => all.set(model.snapshot);
```

`follow` pulls when the owner attaches, when its participant syncs and after change notifications. Several notifications in one turn can share a pull. The first pull also covers entries created before attachment.

## Publish before announcing

```dart
@override
void add({required String text}) {
  final clean = text.trim();
  final id = model.append(clean);
  _publish();
  added.say(id: id, text: clean);
}
```

Why call `_publish()` here too? The board checks the requested ID against `notes.all`. Waiting for the asynchronous model notification risks handing it an ID it cannot find yet. Publishing inside the handler also associates the write with the command. An equal snapshot from the later notification produces no additional change.

## Pick the subscription

| Input | Owner helper | What matters |
|---|---|---|
| The model signals that something changed | `follow` | Read the latest snapshot |
| A device delivers individual scan results | `listen` | Process each stream element while attached |
| Another participant announces a note | `hear` | Keep the fact’s cause when reacting |

A fact is useful for the rule because it marks a particular action. A late subscriber can always read `notes.all` to render existing notes.

## Test an import

The import test in `test/session_test.dart` opens the session with automatic pinning off. It subscribes before changing the model.

```dart
final imported = session.notes.all.changes.firstWhere(
  (items) => items?.isNotEmpty ?? false,
);
session.model.append('River map');
await imported.timeout(const Duration(seconds: 3));
expect(session.pins.latest.value, '');
```

The list grows and the board’s latest ID stays empty. Add another note through the client and the board hears that addition. Next, [make the board enforce its rules](owners.md).
