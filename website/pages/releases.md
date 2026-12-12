# Compare release schemas

Use `schemaBreaks` to compare a proposed vocabulary with one published contract, or `breaksSince` to check every release still in use.

The host [checks live contracts automatically](validation.md). This optional release check lets you catch a break before deployment. If both contracts need to coexist, [version the word](versioning.md).

## Decide what is changing

Suppose a new editor lets users choose a folder when saving a note. The original [notes vocabulary](https://github.com/nogipx/parlance/blob/main/examples/guests/notes_words/lib/notes_words.dart) accepts just the text.

```dart
@CommandWord('add')
void add({@Length(max: 200) required String text});
```

An old caller sends only `text`. If the owner requires `folder`, every such call fails validation before the handler runs. An optional field works if the owner can still file these notes somewhere sensible. Keep the old behavior for an omitted folder.

| Proposed change | Old client with new owner | New client with old owner |
|---|---|---|
| Optional `folder` parameter | Works | Sending `folder` fails |
| Required `folder` parameter | Missing field | Unknown field |
| Raise text limit to 500 | Works | Text over 200 fails |
| Add a required field to the `notes.added` fact | Decoder skips extra field | Decoder needs a field the old owner omits |

**Follow the data.** The owner reads arguments. The client reads facts, state and answers. Expanding what a reader accepts is safe for its old writers. Expanding what a writer sends may surprise its old readers.

## Prove it in a test

In [session_test.dart](https://github.com/nogipx/parlance/blob/main/examples/field_notes/test/session_test.dart), `withFolder` copies the generated schema and changes only the command parameters. The first argument to `schemaBreaks` describes the client’s expectations. The second describes what the owner serves.

```dart
final compatible = withFolder(optional: true);
expect(schemaBreaks(before, compatible), isEmpty);
expect(schemaBreaks(compatible, before), isNotEmpty);
final breaking = withFolder(optional: false);
expect(schemaBreaks(before, breaking), [contains('params.fields.folder')]);
```

An empty result covers the schema. Keep behavior tests too. Moving `notes.added` before the snapshot update could break auto-pin without changing a single field.

## Compare releases in CI

Export `schemaOf` for the generated words in each supported build. In the example below, a small CLI in `examples/field_notes` does this for the notes and board vocabularies. Run the first command on the release build. Archive the JSON with that build. On the candidate build, download the supported releases’ artifacts and pass their paths to the second command.

```bash
fvm dart run bin/schema.dart > released.json
fvm dart run bin/schema.dart released.json
```

The [example tool](https://github.com/nogipx/parlance/blob/main/examples/field_notes/bin/schema.dart) exports both vocabularies. With one or more files it calls `breaksSince(releases, candidate)`, prints each affected file, word and path, and exits with status 1 on a break. Keep artifacts from every version still deployed. Comparing a candidate with its own export only tests the tool.

For a local exercise, export today’s schema, lower the text limit in the **source** vocabulary to 100 and regenerate in `examples/guests/notes_words` with `fvm dart run build_runner build`. Compare again. An old caller could send 150 characters, so expect a break under `notes.add`. Restore the limit and regenerate after the experiment.
