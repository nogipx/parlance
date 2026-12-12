# Owners and guards

Who may pin a note? Does the ID exist? Can we clear the pin right now? Each question has a different source of truth.

## Identify the caller

[Session](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/session.dart) publishes board commands to users and rules. The notebook only accepts user calls.

```dart
host.participant(
  board,
  owners: [PinBoard(notebook)],
  access: WordAccess(callers: Callers.only(['user', 'rule'])),
);
```

A guest asking for `notes.add` sees `WordNotPermitted`. Changing its text cannot help. A rule also needs its own [participant permissions](access.md). We will narrow those down to two addresses in the automation chapter.

## Check a specific request

The board obtains its notebook client through the owner. It observes additions regardless of whether auto-pin is enabled.

```dart
final notes = INotesClient.of(owner: this, target: notebook);
pinned.set('');
latest.set('');
hear(fact: notes.added, onData: (note) => latest.set(note.id));
```

A note ID can be a perfectly valid string and still refer to nothing. [PinBoard](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/board.dart) checks each candidate against the current list.

```dart
guard(
  id: 'known-note',
  word: BoardCommand.pin,
  check: (call) {
    final exists = notes.all.value?.any((n) => n.id == call.params.noteId);
    return exists == true ? null : 'Unknown note';
  },
);
```

Returning `null` lets the request proceed. A reason refuses it. An unavailable snapshot also fails this check. If your application needs to distinguish loading from an unknown ID, check for a missing snapshot first.

## Explain a disabled action

Clearing has no arguments. The board knows the answer before the user taps. The vocabulary declares `@CommandWord('clear', whyNot: true)` and the owner implements the generated hook.

```dart
String? whyNotClear() => pinned.value == '' ? 'Nothing pinned' : null;
```

The editor sees `WordUnavailable` at startup and `WordReady` after a successful pin. A ready button can still race with another caller, so handle [call outcomes](outcomes.md) as well.

## Release resources

See [owner hooks](hooks.md) for the full lifecycle and callback order. The session disposes Links before the host, then closes the model stream. The owner manages its `hear` subscription. Register any extra timer or device handle you create with `onDispose`. Keep the model alive through host disposal so the adapter can detach cleanly.
