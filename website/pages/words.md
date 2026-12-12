# Word types

Choose a word by what the consumer needs to know and who controls the lifetime of the data.

## Seven interactions

| Annotation | Consumer needs | Example |
| --- | --- | --- |
| `@StateWord` | Current value and changes | Light is on |
| `@CommandWord` | An action with one outcome | Switch the lamp |
| `@QueryWord` | An answer computed from parameters | List lit rooms |
| `@FactWord` | Notification of an occurrence | Doorbell rang |
| `@ServerStreamWord` | A sequence from one request | Read a document |
| `@ClientStreamWord` | One answer after sending input | Upload lines |
| `@BidiStreamWord` | Output while sending input | Preview edits |

## State or query

A state gives every reader the latest published value. Use a key when many values have the same shape. A query computes a caller-specific answer on demand. A query handler cannot write Parlance state, publish facts or invoke commands. Keep external effects out of the handler too.

## Command or fact

Use a command when one owner must accept or refuse a request. Publish a fact when the event already happened and zero or more listeners may care. Recent facts are bounded. The default host keeps up to 100 per address subject to its byte budget. `HostLimits.light` keeps none for `recent()`.

## Naming and evolution

The Dart method `setPower` maps to the explicit name `lamp.set_power`. Renaming a Dart member can affect source users even when the portable name stays stable. Changing the portable name affects deployed clients. Publish a distinct word for an incompatible change and migrate consumers before withdrawing the old one.

[Serve two versions of a word](versioning.md), [compare released schemas](releases.md) before publishing and [check deployed clients](mismatches.md) during rollout.

See the [generated vocabulary guide](https://pub.dev/packages/parlance_generator) for annotations and the [schema library](https://pub.dev/documentation/parlance/latest/schema/) for types.
