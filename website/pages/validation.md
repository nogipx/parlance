# Automatic validation

Parlance validates arguments, answers, state writes, facts and stream items against the live word definition. The registry checks command arguments before the owner’s guards or handler run.

## Where the schema comes from

Suppose a command accepts up to 200 UTF-16 code units and its owner rejects blank notes. The author declares the length limit once in the [notes vocabulary](https://github.com/nogipx/parlance/blob/main/examples/guests/notes_words/lib/notes_words.dart).

```dart
@CommandWord('add')
void add({@Length(max: 200) required String text});
```

1. **During generation**, the generator checks names and rejects duplicate words. It turns the parameter into a required field in a `RecordShape` with `TextType(maxLength: 200)`. Dart catches a missing named argument or an incompatible static type. The length depends on the value at runtime.
2. **When the owner attaches**, Parlance checks vocabulary and word names, verifies that words belong to their vocabulary and registers the owner’s live definitions. The generated owner base supplies the parameter shape and handler together.
3. **When the client is created**, it reports the words it was built against. The host compares those expectations with the definitions it has and rechecks affected words when definitions change. The host can report [incompatibility](mismatches.md) before the first call.
4. **On each call**, the registry uses the owner’s live definition to decide whether the actual arguments are valid. This happens even when the caller never asks for status.

## Follow a command through the registry

For a command that reaches the [registry](https://github.com/nogipx/parlance/blob/main/packages/parlance/lib/src/registry/registry.dart), the lookup selects the exact target and word version. An unknown command yields `Refusal.unknownCommand`. For a known command the registry admits its parameters in one of two ways.

- **Same generated shape.** A local call sharing the exact same shape object can check the Dart record directly. This path still enforces the length limit.
- **Different shape or JSON.** The registry checks the JSON against the live type before decoding it into the owner’s Dart representation. It rejects unknown keys, missing required fields and values outside the declared bounds. It fills declared defaults for omitted arguments.

A parameter mismatch becomes `CallRefused` with `Refusal.invalidParams`. A generated command method surfaces this through `CallNotDone.result`. For accepted parameters the registry checks access, availability and guards before invoking the handler. A participant or transport may also reject a request before it reaches this point.

## See which check wins

What happens when a caller sends 201 spaces? The [example test](https://github.com/nogipx/parlance/blob/main/examples/field_notes/test/compatibility_test.dart) sends three requests through the generated client and inspects the owner’s model. The test helper `refused` matches the refusal code inside `CallNotDone`.

```dart
await expectLater(
  notes.add(text: ' ' * 201),
  refused(Refusal.invalidParams),
);
await expectLater(notes.add(text: '   '), refused(Refusal.denied));
expect(session.model.snapshot, isEmpty);

await notes.add(text: 'x' * 200);
expect(session.model.snapshot.single.text.length, 200);
```

The first input violates both rules. Its length fails before trimming. The second fits the schema, so the [non-blank guard](owners.md) gets to decide. Only the third reaches the handler. The length uses Dart `String.length` in UTF-16 code units.

## What else runs automatically

| Operation | Check | On invalid data |
|---|---|---|
| Command or query arguments | Live parameter record before dispatch | `CallRefused` with `invalidParams` |
| Command or query with a declared answer | Returned value before success is reported | `CallFailed` for a type mismatch. The handler has already run. |
| Local state write | Key and state shape before storing the new value | A value mismatch throws `TypeMismatch`. The old value remains. |
| Local fact publication | Payload shape before publishing | A value mismatch throws `TypeMismatch`. Listeners receive no such fact. |
| [Stream](streams.md) | Opening parameters, then input and output items as they flow | Invalid data can terminate the stream with `StreamFailureCode.invalidArgument` |

Constraints belong to the word that declares them. The 200-unit limit on `notes.add` does not automatically apply to `notes.all` or `notes.added`. A background import that writes through the model bypasses the command. Its published snapshot still has to satisfy the state schema.

## When the client and owner disagree

A client built for 200 units can meet an owner that only accepts 100. The host records a mismatch at `params.fields.text.type.maxLength`. A short note still passes. A 150-unit note fails at the live boundary. The registry never truncates it or redirects it to another version.

Run `fvm flutter test test/compatibility_test.dart` from `examples/field_notes` to reproduce both paths. See [word versions](versioning.md) for serving two contracts side by side.
