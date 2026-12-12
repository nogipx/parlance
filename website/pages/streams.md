# Stream data

A document store accepts lines, saves them and returns a count. Pick a stream direction according to who produces the sequence.

## Declare the contract

The [document vocabulary](https://github.com/nogipx/parlance/blob/main/packages/parlance/example/streams/words.dart) exposes three operations. Input streams are positional. Ordinary parameters are named.

```dart
@Vocabulary('documents')
abstract class Documents {
  @ServerStreamWord('read')
  Stream<String> read({required String name});

  @ClientStreamWord('save', callers: Callers.anyone)
  Future<int> save(Stream<String> lines, {required String name});

  @BidiStreamWord('preview', callers: Callers.anyone)
  Stream<String> preview(Stream<String> lines, {String prefix = ''});
}
```

## Save and read

With the generated client bound to the store, send two lines and wait for the owner’s final answer. The read stream here is finite, so collecting it into a list is safe for this small example.

```dart
final saved = await documents.save(
  Stream.fromIterable(['first line', 'second line']),
  name: 'notes',
);
print(saved);
print(await documents.read(name: 'notes').toList());
```

Expect `2` and `[first line, second line]`. The example store buffers input before committing. For large uploads, write incrementally to temporary storage and commit only after successful completion.

## Finish both directions

Closing the input of a bidirectional stream leaves the owner free to produce final output. Keep listening until the output closes. The complete example passes `prefix: '> '`, so its final preview line is `> done`. With the default empty prefix, the final line is `done`.

Cancel a subscription when its consumer leaves. Treat `StreamFailure` as terminal. To resume an interrupted transfer, define a position or checkpoint in your own protocol. Stream elements have no automatic replay.

## Run the complete example

From a repository checkout with dependencies resolved, run the [RPC example](https://github.com/nogipx/parlance/blob/main/packages/parlance/example/streams.dart).

```bash
cd packages/parlance
fvm dart run example/streams.dart
```
