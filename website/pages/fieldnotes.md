# Run Field Notes

Build a notebook and a pin board that can evolve independently. A Flutter screen uses both. A rule can pin new notes automatically.

## Try it first

[Open Field Notes](../../examples/field_notes/). On the docs site this opens the app in your browser. On GitHub it opens the example project. Notes stay in memory until you reload.

1. Add **River crossing**, then **Camp site**. The second note has a gold pin and the label **Latest**.
2. Pin **River crossing**. The pin moves, but **Latest** stays on **Camp site**. The board remembers two different things.
3. Press **Clear pin**. It becomes unavailable. Both notes remain.
4. Turn off **Auto-pin new notes** and add another note. It gets the **Latest** label and stays unpinned. Turn the switch back on to pin future additions.
5. Submit a few spaces. The app keeps your draft and shows why it was refused.

## Run the same code locally

From the repository root with FVM installed, run the following commands. The [example directory](https://github.com/nogipx/parlance/tree/main/examples/field_notes) includes generated clients.

```bash
fvm flutter pub get
cd examples/field_notes
fvm flutter test
fvm flutter run -d chrome
```

The remaining chapters give paths relative to this directory. You can also follow the call from a terminal with `fvm dart run bin/trace.dart`.

## Choose the boundaries

| Participant | Responsibility | Start reading |
|---|---|---|
| `module/notes` | Store notes, validate additions, publish snapshots and facts | `lib/notebook.dart` |
| `module/board` | Remember the latest addition and the current pin | `lib/board.dart` |
| `user/local` | Send commands and read the results | `lib/notes_bloc.dart` |
| `rule/pin` | React to additions by requesting a pin | `lib/session.dart` |

The session creates one host. The screen receives two generated clients. Only the notebook adapter needs a reference to the underlying model. The board can work with any notebook that serves the same vocabulary.

```dart
final user = host.participant(editor);
notes = INotesClient(participant: user, target: notebook);
pins = IBoardClient(participant: user, target: board);
```

## Follow one save

The adapter handles `notes.add`, updates `notes.all` and announces `notes.added`. Two listeners now have work. The board records the latest ID. The rule calls `board.pin`. The screen sees the resulting state changes independently.

Start with [the model](model.md), or jump to [Flutter and BLoC](flutter.md), [automation](automation.md) or [tracing](tracing.md).
