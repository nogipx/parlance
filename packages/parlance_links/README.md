# parlance_links

Connect independent [Parlance](https://pub.dev/packages/parlance) modules in the application that assembles them. A notebook publishes a fact. A board accepts a command. The application decides whether each new note should be pinned.

## Install a Dart rule

The [Field Notes session](https://github.com/nogipx/parlance/blob/main/examples/field_notes/lib/session.dart) grants a separate participant access to one fact and one command. The rule uses the generated words from both modules.

```dart
final links = Links(host.participant(automation));
links.install([
  Rule.on(notebook, NotesFact.added, id: 'pin-new-note')
      .mode(RunMode.latest)
      .call(board, BoardCommand.pin.from((note) => (noteId: note.id))),
]);
```

The fact determines the type of `note`. The command determines the required parameter record. Use `.send(target, command)` for a parameterless command. Chain calls to run them in order. Each mapping receives the original event. A failed call stops later steps and leaves completed effects in place.

## Wait for edits to settle

For an editor with a text state and a storage module accepting a text parameter, an autosave rule looks like this.

```dart
Rule.changes(editor, EditorState.text, id: 'autosave')
    .debounce(const Duration(seconds: 2))
    .when((text) => text.isNotEmpty)
    .whenState(settings, SettingsState.autosave, (enabled) => enabled)
    .mode(RunMode.latest)
    .call(storage, StorageCommand.save.from((text) => (text: text)))
```

The first value establishes a baseline. Removal clears the baseline and pending debounce. The filter runs after the quiet period. The rule subscribes to the settings module and checks the setting on admission and before dispatch. Missing or unreadable settings prevent the save. Changing a setting alone does not trigger a save.

For a keyed state pass `key:` to `changes` or `whenState`. Allow the participant to read every state it needs.

## Choose a timing policy

- `debounce(duration)` keeps the last event until input goes quiet.
- `throttle(interval)` skips further admissions until the interval expires.
- `delay(duration)` waits at the start of each run, occupying its execution slot.
- `holdFor(duration)` applies to state changes. With `when`, it fires once per continuous match using the latest matching value. Without a predicate the value must remain unchanged.

## Handle concurrent events

- `RunMode.single` skips events while a run is busy. This is the default.
- `RunMode.queue` keeps up to `queueLimit` waiting events in order, ten by default.
- `RunMode.latest` replaces the pending event while the current run finishes.

## Load rules from data

Use `await links.load(decodedList)` for rules edited at runtime. The equivalent pin rule is JSON.

```json
[
  {
    "id": "pin-new-note",
    "mode": "latest",
    "when": {"fact": "module/notes/notes.added"},
    "do": {
      "call": "module/board/board.pin",
      "params": {"noteId": "$trigger.id"}
    }
  }
]
```

Check `links.problems` after loading. Links checks mappings against the descriptors visible at load time. Unknown words can appear later. Extension payloads and dynamic fields may only be known at runtime. The host checks permissions and parameters on each call. Rules with unreadable conditions are excluded from this load. Reload them after access changes.

## Observe and stop

- `onSkip` reports the rule ID and reason for a skipped event.
- `onRun` receives the original data and a nullable failure reason. Avoid logging sensitive payloads.
- `onError` receives exceptions and conversation limit errors.

Use `add(rule)`, `disable(id)`, `enable(id)` and `remove(id)` for independent lifetimes. Disabling cancels timers and queued work. Re-enabling starts from current state without replay. Both `install` and `load` replace the whole set. Across a connection, await the participant's `settle()` before publishing a fact that must reach a new subscription.

Inspect `links.rules` or `links.status(id)`. A snapshot includes triggers, state dependencies, calls, pending timers, queue depth and the most recent decision or completion. `links.uses(NotesFact.added, target: notebook)` filters by a generated word and publisher. Omit the target to search across publishers.

The state feed includes the cause of each committed write. Links applies a default budget of 16 runs per conversation and tracks up to 256 recent conversations. It also tracks its last 256 outgoing calls with a cause to recognize feedback when a remote host keeps no history. These bounds are a safeguard. Design rules so their actions eventually stop producing triggers.

Call `await links.dispose()` before closing the participant. It removes subscriptions, timers and queued work. A command already dispatched can still finish.
