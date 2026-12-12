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

## Connect the modules

The notebook publishes additions. The board knows how to pin a note. Neither module decides whether adding a note should also pin it. That choice belongs to the application, in [session.dart](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/session.dart).

```dart
links = Links(host.participant(automation));
```

A rule that only listens and calls needs no vocabulary of its own. Install the rule after both modules are ready.

```dart
links.add(
  Rule.on(notebook, NotesFact.added, id: 'pin-new-note')
      .mode(RunMode.latest)
      .call(board, BoardCommand.pin.from((note) => (noteId: note.id))),
);
```

Dart infers the type of `note` from the generated fact. The command's `from` checks the parameter record against `BoardPin`. Renaming either field in the contract makes the mapping fail analysis. At runtime the board applies the same guard as it does for a manual pin.

## Let the user switch it off

In [Field Notes](fieldnotes.md), turn off **Auto-pin new notes** and save another note. The latest label moves. The pin stays where you put it. Turn the switch back on and save again. Only the new addition moves the pin.

```dart
bool get autoPin => links.status('pin-new-note')!.enabled;

set autoPin(bool value) {
  if (value) {
    links.enable('pin-new-note');
  } else {
    links.disable('pin-new-note');
  }
}
```

Disabling stops that rule's subscriptions, timers and queued work. Re-enabling establishes a fresh state baseline and listens for future facts. Use `links.remove(id)` to forget the definition. Other rules continue running. Use `links.install(rules)` to replace the entire set.

## Choose what happens during a slow call

Imagine the board is still pinning A when B and C arrive.

| Mode | Pins requested |
| --- | --- |
| `RunMode.single` (default) | A. Both later events are skipped while busy. |
| `RunMode.queue` | A, B, C in order, if both fit in the queue. |
| `RunMode.latest` | A, then C. C replaces the pending B. |

The board only needs the newest note, so the example uses `latest`. A command already running can still finish. For a rule that should wait for typing to stop, use `Rule.changes` with `debounce`. The first state value establishes a baseline. To react to every addition, use a fact as above.

## Conditions and timing

Use `when` for a test on the event itself. For a setting owned by another module, use `whenState(settings, SettingsState.autoplay, (on) => on)`. Give the rule permission to read that state. It subscribes automatically and waits for a new trigger if the setting is missing, unreadable or false. Changing the setting alone never starts the command. Across RPC, await the participant's `settle()` before sending the first event.

| Policy | When to use it |
| --- | --- |
| `debounce` | Save the latest edit after a quiet period. |
| `throttle` | Admit at most one notification in each interval. |
| `holdFor` | Act once when a state has satisfied a predicate continuously. Without a predicate, the value must stay unchanged. |
| `delay` | Wait before the first command of each admitted run. This occupies the rule while it waits. |

A state write carries its own ID and cause. Links can follow a chain through a state change without querying history. The conversation limit defaults to 16 runs per chain and tracks the last 256 conversations per Links instance. Avoid feedback loops as part of normal control flow.

## Inspect a rule

Use `links.rules` to list snapshots, or `links.uses(NotesFact.added, target: notebook)` to find rules that reference one publisher. Each snapshot separates triggers, conditions and commands into `listensTo`, `reads` and `calls`. Check `running`, `queued` and `pending` for ongoing work. The most recent decision or completion appears in `last`, with `skip` or `failure` when applicable.

Use `onSkip` for skipped events, `onRun` for completed runs and `onError` for exceptions. Dispose Links before closing the host.

## Test the observable result

Completing `notes.add` tells you the save finished. The rule has its own command. Subscribe before triggering it and wait for the expected state with a timeout.

```dart
final pin = session.pins.pinned.changes.firstWhere((id) => id == 'n1');
await session.notes.add(text: 'Map the river path');
await pin.timeout(const Duration(seconds: 3));
```

Compare with `Session.open(autoPin: false)` in the import test. The board still updates `latest` after an addition. Only a manual pin changes `pinned`. That difference is the entire behavior the rule owns.
