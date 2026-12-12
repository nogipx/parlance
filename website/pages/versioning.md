# Word versions

Each word can have multiple versions in the same vocabulary. Use `version: 2` on a word annotation to publish a second contract alongside the first. Each version has its own address, schema and access policy.

## Declare both versions

Suppose existing clients call `notes.add` with text alone. New clients must also supply a folder. Adding a required argument to the existing command would break those older clients. Keeping both declarations lets the generator produce both routes.

```dart
@Vocabulary('notes')
abstract class Filing {
  @CommandWord('add')
  void add({@Length(max: 200) required String text});

  @CommandWord('add', version: 2)
  void addToFolder({
    @Length(max: 200) required String text,
    required String folder,
  });
}
```

The Dart member names distinguish the methods in your code. The generator builds the portable name from the vocabulary, annotation name and version. Renaming `addToFolder` in Dart leaves the portable name unchanged.

| Dart member | Portable name | Address on the notebook |
|---|---|---|
| `add` | `notes.add` | `module/notes/notes.add` |
| `addToFolder` | `notes.add.v2` | `module/notes/notes.add.v2` |

An omitted version means the first version. Explicit versions start at 2. The generator rejects `version: 1` and dotted annotation names such as `'add.v2'`. The registry reserves a final `.vN` suffix and rejects `.v0`, `.v1`, `.v02` and `notes.v2.add`. Other words in the vocabulary keep their names.

## Serve both contracts

The generator creates two handlers. This owner gives old callers the original inbox behavior and shares the storage operation with the new handler.

```dart
final class FilingOwner extends FilingOwnerBase {
  final saved = <({String text, String folder})>[];

  @override
  void add({required String text}) => addToFolder(text: text, folder: 'Inbox');

  @override
  void addToFolder({required String text, required String folder}) {
    saved.add((text: text, folder: folder));
  }
}
```

The delegation inside `add` is a direct Dart call. The registry sees one v1 invocation. It does not run v2 access checks or guards for that internal call. Put shared business invariants in the shared implementation and review permissions for each published address.

## Call each version

The test attaches a single `FilingOwner`. The existing `INotesClient` and new `IFilingClient` point to the same target.

```dart
await old.add(text: 'River');
await current.addToFolder(text: 'Bridge', folder: 'Survey');
expect(owner.saved, [
  (text: 'River', folder: 'Inbox'),
  (text: 'Bridge', folder: 'Survey'),
]);
```

Parlance resolves the exact word requested. There is no latest-version lookup or automatic conversion between contracts. A tool can parse a portable name with `wordVersion` from `package:parlance/tools.dart`.

```dart
expect(wordVersion(FilingCommand.addToFolder.name), (
  word: 'notes.add',
  version: 2,
));
```

## Meet an older owner

When a target publishes only the original command, a client built with both versions can check their availability independently.

```dart
expect(current.status(FilingCommand.add), isA<WordReady>());
expect(current.status(FilingCommand.addToFolder), isA<WordMissing>());
```

Offer the original inbox action when that behavior is acceptable. If a user chose a specific folder, preserve the draft and explain that this host cannot file it there. Silently retrying v1 would lose the folder choice.

A [WordMismatch](mismatches.md) means the requested name exists with an incompatible definition. Publishing v2 beside v1 avoids changing v1’s promise. Replacing the sole declaration with v2 would leave v1 callers with a missing word.

## Version states, facts and streams

The same `version` parameter is available on state, query, fact and all three stream annotations. Each version has its own schema and access policy.

- **States.** Write both representations from one model in the owner’s `batch` when they must change together. Writing v2 alone leaves v1 readers on their previous value.
- **Facts.** Publish each supported payload explicitly. Give each publication its own message ID. A rule listening to both can react twice to one business event.
- **Queries and streams.** Keep a handler for each supported signature. A stream opened on v1 continues to use its v1 contract.

## Retire a version

Deploy both versions first. Move callers, stored commands, Links rules and address-based grants to the new name. Check local callers at build time. For external callers, inspect `registry.usesOf` with the old full address while it is still published. Usage tracking is bounded and excludes in-process calls. Check which older clients may reconnect before withdrawing the word.

Run the [example test](https://github.com/nogipx/parlance/blob/main/examples/field_notes/test/versions_test.dart) with `fvm flutter test test/versions_test.dart` from `examples/field_notes` to verify both deployment scenarios. [Compare release schemas](releases.md) to catch accidental removal of an older version.
