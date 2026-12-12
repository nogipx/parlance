# How it fits together

Imagine two lamps in two rooms. They understand the same command, yet each has its own switch, owner and current value.

## Share a vocabulary

The vocabulary defines portable names and Dart types. Keep it in a small package that both modules import. Ship the generated part with the package so consumers can use the typed client without running your generator.

| Role | In the lamp example |
| --- | --- |
| Host | Creates the registry and decides who can join |
| Principal | Identifies a caller or target, such as `resident/ann` |
| Participant | A live connection to the host under a principal |
| Owner | Implements the handlers and publishes the values |
| Client | Binds a caller to a specific target |

## Choose a target

Add this inside the [first program](quickstart.md), after creating Ann. Each room gets a separate owner. Changing one lamp leaves the other alone.

```dart
const hall = Principal('room', 'hall');
host.participant(hall, owners: [KitchenLamp()]);
final second = ILampClient(participant: ann, target: hall);
await second.setPower(enabled: true);
for (final target in await ann.targets(vocabulary: LampVocabulary.name)) {
  print(target.principal);
}
```

Discovery lists actual publications. Denied words can still appear with their status. Choose a target explicitly and check the typed client’s status for compatibility. An empty discovery result can also mean the remote view is offline.

## Read an address

In `room/kitchen/lamp.set_power`, the target is `room/kitchen` and the portable word is `lamp.set_power`. A target may publish several vocabularies. Each pair of target and vocabulary has one active publisher.

In an access rule, `room` can match every room. In routing, `room` addresses only the principal with that exact name. A missing kitchen never redirects the call to the hall.

## End a lifetime

Use [owner hooks](hooks.md) to start subscriptions on attachment and release resources on withdrawal. Keep an owner attached for as long as its state should exist. Disposing its participant withdraws its words. Persist important domain values in the owner’s model and publish them again when a new owner starts. Call `await host.dispose()` at application shutdown.
