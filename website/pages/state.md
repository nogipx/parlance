# Watch state and facts

A screen opening late needs the light’s current value. A doorbell sound should play only when somebody rings. Those requirements call for different subscriptions.

## Render the current value

Replace the command and print inside the [lamp program](quickstart.md) with this block. The subscription emits the current value first and follows later changes. Waiting for the first delivery makes the two steps visible.

```dart
final sub = lamp.on.changes.listen(print);
try {
  await ann.settle();
  await lamp.setPower(enabled: true);
  await ann.settle();
} finally {
  await sub.cancel();
}
```

Expect `false` followed by `true`. Writing the same value again produces no change. In a UI, keep the subscription for the screen’s lifetime. Check `lamp.status(LampState.on)` before treating an absent value as a device reading.

## Track several rooms

When one house owns every light, use a keyed state. The [house vocabulary](https://github.com/nogipx/parlance/blob/main/packages/parlance/example/house/words.dart) declares `@StateWord('light', keyOf: 'room')`. On the owner, write `light.set('kitchen', true)`. On a house client, use `house.light.changesOf('kitchen')` for one room or `house.light.changes` for the map. Use `has(key)` to distinguish a missing key from a stored null.

## React to an event

The same house publishes a doorbell fact. Subscribe to `house.rang.payloads` for the data, or to `house.rang.facts` when you need the sender, time and event ID.

```dart
final rings = house.rang.facts.listen((event) {
  print('${event.by} rang at ${event.at}');
});
```

Cancel `rings` when the screen closes. For a history panel, `await house.rang.recent(10)` returns retained facts oldest first. History and subscription are separate operations. Reading first can leave a gap. Subscribing first can overlap, so buffer live events and deduplicate by ID when merging.

## Handle missed events

A remote participant can report `factsLost` after falling behind. Refresh a history panel from its authoritative source. If a delivery must be acknowledged, model pending items as keyed state and remove each item only after a successful acknowledgement.
