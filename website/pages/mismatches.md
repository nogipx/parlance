# Detect incompatibility

Parlance compares the contract a generated client expects with the definition the target publishes under the same name. The host can report a mismatch before the client makes a call.

## A narrower parameter limit

Suppose an editor’s generated `INotesClient` expects `notes.add` to accept text up to length 200. The owner publishes the same command with a limit of 100. Both sides use the same word name, so Parlance compares the two definitions.

```dart
@Vocabulary('notes')
abstract class ShortNotes {
  @CommandWord('add')
  void add({@Length(max: 100) required String text});
}
```

## Inspect the client

```dart
expect(client.status(NotesCommand.add), isA<WordMismatch>());
expect(client.status(NotesState.all), isA<WordMissing>());
```

The typed client has both definitions to compare. A lookup by address alone lacks the client’s expected type. Use `client.mismatches` to review the vocabulary and `statusChanges` on a typed word to update a screen as owners change.

| Status | Next check |
|---|---|
| `WordMissing` | Verify the target and that its owner publishes this word. The test owner only publishes `add`. |
| `WordMismatch` | Compare the expected schema with the live entry. |
| `WordNotPermitted` | Inspect caller policy and participant grants. |
| `WordUnavailable` | Show the owner’s reason and watch for readiness. |

## Inspect the host

Creating the generated client reports the vocabulary it was built against. Import `HostRegistry` from `package:parlance/tools.dart` for host diagnostics.

```dart
final issue = host.registry.mismatches.single;
expect(issue.by, editor);
expect(issue.breaks.single.path, 'params.fields.text.type.maxLength');
expect(issue.breaks.single.certain, isFalse);
```

In production, iterate over all entries. Read `registry.mismatches` for the current set and observe `registry.mismatchChanges` for updates. An event with an empty `breaks` list clears a previous report. Check status again because the word may have disappeared. Correlate `by` with the participant, `word` with the affected word and `from` with the generated package version when available. A client reports its entire vocabulary, including words it might never call.

For each `WordBreak`, read `kind`, `path`, `was`, `now` and `certain`. Here the bound changed from 200 to 100. The path points into the **schema**. The [live parameter check](validation.md) applies that bound to the actual text on each call.

## Interpret certainty

A required new argument missing from an old contract is a certain break. A narrower parameter limit affects only some values. A possible break still deserves a rollout decision.

```dart
await client.add(text: 'River');
await expectLater(
  client.add(text: 'x' * 150),
  throwsA(
    isA<CallNotDone>().having(
      (e) => (e.result as CallRefused).code,
      'code',
      Refusal.invalidParams,
    ),
  ),
);
expect(owner.saved, ['River']);
```

The diagnostic leaves the decision to the application. This test deliberately attempts both calls. A real editor could warn the user, preserve the draft and require an owner upgrade for long notes. Never silently truncate a note to make it fit.

On the read side, adding an enum value can leave old readers unable to decode it. The registry can promote a possible break to certain when that value appears in a state, fact or answer. Give growing enums a fallback in the reader **before** shipping new values. The [unknown value tests](https://github.com/nogipx/parlance/blob/main/packages/parlance/test/participant/unknown_values_test.dart) show this transition.

## Diagnose remote sessions

A remote participant first sends fingerprints of its expected schemas. The host requests unfamiliar definitions. Canonicalization sorts object keys and leaves descriptions out. A different fingerprint prompts comparison. Even compatible additions can change a fingerprint.

If joining fails, check protocol and required features first. Once connected, inspect the typed status and host report. For a refused call, inspect the actual parameters and outcome. If all checks pass but behavior changed, run contract tests for meaning, units and event order. See [release checks](releases.md) for comparing builds before deployment.

## Run the example

The [compatibility test](https://github.com/nogipx/parlance/blob/main/examples/field_notes/test/compatibility_test.dart) creates both sides on a local host. From `examples/field_notes`, run `fvm flutter test test/compatibility_test.dart` to see which calls reach the owner.
