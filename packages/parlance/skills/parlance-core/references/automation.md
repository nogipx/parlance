# Cross-module automation

Use an owner's `hear` hook for reactions intrinsic to that owner's model. Use
`package:parlance_links/parlance_links.dart` in the composition layer when the
application decides how independent modules interact. Keep invariants and
authorization in the receiving owner and host, even when a rule checks a condition.

## Bind generated words

Check the consuming project's resolved versions. The typed API here requires
`parlance_links` 0.4.0 and `parlance` 0.4.3 or compatible versions.
A `Principal` selects **which instance**. A generated word selects **what it
publishes**. A third principal runs the rule with its own grants. In Field Notes,
the notebook and board already have owners when the application connects them.

```dart
const notebook = Principal('module', 'notes');
const board = Principal('module', 'board');
const automation = Principal('rule', 'pin');
```

```dart
host.setParticipantAccess(
  automation,
  allowed: {
    WordAddress(notebook, NotesFact.added.name): WordRole.fact,
    WordAddress(board, BoardCommand.pin.name): WordRole.command,
  },
);
links = Links(host.participant(automation));
```

```dart
links.add(
  Rule.on(notebook, NotesFact.added, id: 'pin-new-note')
      .mode(RunMode.latest)
      .call(board, BoardCommand.pin.from((note) => (noteId: note.id))),
);
```

Import `package:parlance/app.dart`, Links and the generated vocabulary libraries.
Declare `links` as a session-owned `Links`. The board must allow the rule to call
`pin`. Mapping only the ID still gives the participant the entire fact.
Use `command.from` to type-check the parameter record. Use `.send(target, command)`
for a parameterless command. Each step receives the original trigger. A failed
command stops later steps by default. Completed effects remain.

## Choose a trigger and policy

- Use `Rule.on` for a fact and `Rule.changes` for changes between present state
  values. The first state value establishes a baseline. Pass `key:` for keyed states.
- Use `when` for a payload predicate. For a separate setting, use
  `.whenState(settings, SettingsState.autoplay, (on) => on)` where `settings`
  is the settings module's principal. Grant read access to that state. It gates
  execution and never triggers the rule itself. Missing or unreadable values block it.
- `debounce` waits for quiet. `throttle` limits admissions. `delay` occupies the
  run before its first command. State-only `holdFor` fires once per continuous
  match of `when`, or after a stable value when there is no predicate.
- With A running and B then C arriving, `single` skips both, `queue` keeps them
  in order up to `queueLimit`, and `latest` keeps C pending. A can still finish.
- Design reactions to stop producing their own triggers. Links tracks a bounded
  conversation budget across state writes and facts, including on light hosts.

## Manage and diagnose

Use `add`, `disable`, `enable` and `remove` for one rule. Re-enabling starts
fresh. Both `install` for Dart and `await links.load(decodedList)` for JSON replace
the whole set. Use JSON for rules edited at runtime. Specify exact target/word
addresses and inspect `links.problems` after loading. Validation uses the visible
catalog. Words that arrive later still need runtime checks.

Inspect `links.rules`, `links.status(id)` and `links.uses(NotesFact.added, target: notebook)`.
Check `enabled`, `running`, `queued`, `pending`, `last`, `skip` and `failure`.
Use `onSkip`, `onRun` and `onError` to observe decisions over time. Avoid logging
raw trigger data.

Across RPC, await `participant.settle()` after registering subscriptions.
In tests, subscribe to the expected effect before triggering it. Completion
of the initiating command does not await the rule's command. Test disabled
behavior, permission denial and busy runs. Dispose Links before the host.
