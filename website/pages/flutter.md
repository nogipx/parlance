# Flutter and BLoC

Render existing notes immediately, react to changes from other participants and keep the draft when saving fails.

## Start with a snapshot

[NotesBloc](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/notes_bloc.dart) takes `INotesClient` and `IBoardClient`. Its initial state calls `_read` before the first event. A screen opened after a save can already show that note.

```dart
notes: notes.all.value ?? const <Note>[],
pinned: board.pinned.value,
latest: board.latest.value,
canClear: board.status(BoardCommand.clear).ready,
saving: saving,
error: error,
```

Here the local notebook attaches before the screen opens. For a remote screen, distinguish an absent snapshot from an empty list so that loading never looks like data loss.

## Watch once

The constructor queues a single `_Watch` event. Its handler stays alive while the bloc manages these subscriptions.

```dart
void refresh(Object? _) =>
    emit(_read(notes, board, saving: state.saving, error: state.error));
await Future.wait([
  emit.onEach(notes.all.changes, onData: refresh),
  emit.onEach(board.pinned.changes, onData: refresh),
  emit.onEach(board.latest.changes, onData: refresh),
  emit.onEach(board.statusChanges(BoardCommand.clear), onData: refresh),
]);
```

Refreshing preserves an in-progress save and any refusal. A background change to the pin should never erase the editor’s error message. The root widget closes the bloc before closing its session.

## Clear the draft once

The widget sends `Save(draft.text)`. The bloc calls `notes.add` and translates `CallNotDone` into a message. The [screen](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/main.dart) keeps the text controller local and reacts only to the end of a save.

```dart
listenWhen: (previous, next) => previous.saving && !next.saving,
listener: (_, state) {
  if (state.error == null) draft.clear();
},
```

The filter is local too. It searches loaded notes case-insensitively. The vocabulary also offers `notes.search`, a finite, case-sensitive stream over a snapshot. Use that [stream](streams.md) when you need results from the owner.

## Verify the interaction

```bash
fvm flutter test test/screen_test.dart
```

The widget test submits spaces, checks the retained text, saves a valid note, clears the automatic pin and pins the same note again. The test runs the real session, including its [Links rule](automation.md).
