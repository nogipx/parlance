# Automate a pin

Automatically pin the newest addition while leaving the user free to clear it. This rule listens for `notes.added`. Clearing a pin changes board state without firing that trigger again.

## Limit the rule

The rule runs as `rule/pin`. Grant it the fact it consumes and the command it needs.

```dart
host.setParticipantAccess(
  automation,
  allowed: {
    WordAddress(notebook, NotesFact.added.name): WordRole.fact,
    WordAddress(board, BoardCommand.pin.name): WordRole.command,
  },
);
```

The rule receives the whole fact, including note text. If rules should see only IDs, publish a separate, smaller fact. Mapping one field into the command does not hide the rest of the trigger.

## Map the payload

In [session.dart](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/session.dart), Links belongs to a participant with an open `rules` vocabulary. Its rule refers to the same generated names the editor uses.

```dart
await links.load([
  {
    'id': 'pin-new-note',
    'when': [
      {'fact': WordAddress(notebook, NotesFact.added.name).toString()},
    ],
    'do': [
      {
        'call': WordAddress(board, BoardCommand.pin.name).toString(),
        'params': {'noteId': r'$trigger.id'},
      },
    ],
  },
]);
if (links.problems.isNotEmpty) throw StateError(links.problems.join(', '));
```

Dart’s raw string leaves `$trigger.id` for Links to resolve. If the fact contains `id: n1`, the board receives `noteId: n1`. The same guard runs for manual and automatic pins.

## Test the observable result

Completing `notes.add` tells you the save finished. The rule has its own command. Subscribe before triggering it and wait for the expected state with a timeout.

```dart
final pin = session.pins.pinned.changes.firstWhere((id) => id == 'n1');
await session.notes.add(text: 'Map the river path');
await pin.timeout(const Duration(seconds: 3));
```

Compare with `Session.open(autoPin: false)` in the import test. The board still updates `latest` after an addition. Only a manual pin changes `pinned`. That difference is the entire behavior the rule owns.
