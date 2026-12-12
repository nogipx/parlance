# Owner hooks

Register callbacks in an owner’s constructor to publish a model’s current state, process individual events and release resources when the owner leaves. Parlance ties these callbacks to the owner’s lifetime.

## Choose a hook

| What you have | What to use | When it runs |
|---|---|---|
| A model with a current value | `follow` | On initial sync, explicit sync and change notifications |
| A Dart stream of events | `listen` | For each delivered event while attached |
| Another owner’s fact | `hear` | For each live fact, preserving its cause |
| A resource owned by this instance | `onDispose` | Once on withdrawal |
| Setup that needs the participant | `whenAttached` | After this owner’s words are defined |

The generated base implements `IOwner`. Import `package:parlance/schema.dart` for the `OwnerTools` extension. If your class already defines a member called `listen`, use `OwnerTools(this).listen(...)` to select the extension explicitly.

## Follow a model

A dimmer can change by hand. Its device exposes the current level and a stream that signals when to look again. In the [lamp owner test](https://github.com/nogipx/parlance/blob/main/packages/parlance/test/owners/owner_tools_test.dart), the constructor connects them to a generated state writer. The counter makes each pull visible.

```dart
follow(
  pull: () {
    pulls++;
    level.set(device.level);
  },
  on: device.changed,
);
```

On attachment, the first pull publishes the device’s existing value even if the device has never sent a notification. In this test, `attach()` registers the lamp with participant `p`. Calling `p.sync()` pulls again. Multiple notifications in one turn schedule a single refresh. Registering another `follow` after the initial sync runs its pull immediately.

```dart
attach();
p.sync();
expect(lamp.pulls, 2);

device
  ..turn(5)
  ..turn(6);
await p.settle();
expect(lamp.pulls, 3);
```

The three pulls are attachment, explicit sync and the two changes together. Readers see level 6. If both events matter individually, use `listen`.

## Listen or hear

For a device stream, register a callback in the constructor. This [dial owner](https://github.com/nogipx/parlance/blob/main/packages/parlance/test/owners/owner_tools_more_test.dart) remembers whether the power is on.

```dart
listen(on: power, onData: (on) => this.on = on);
```

Parlance starts listening at attachment and cancels the subscription on withdrawal. After the callback, Parlance schedules a recheck of command availability. The owner can therefore expose a change in readiness even when it publishes no state.

For a Parlance fact, use a generated client bound to the owner. This book records who rang a doorbell.

```dart
final class _Book extends BookOwnerBase {
  _Book() {
    hear(
      fact: IDoorClient.of(owner: this, target: const Principal('door')).rang,
      onData: (r) => last.set(r.who),
    );
  }
}
```

The [causality test](https://github.com/nogipx/parlance/blob/main/packages/parlance/test/owners/hear_test.dart) checks that the write’s parent is the fact ID. The book owns the write. Inside the callback, `by` tells you on whose behalf the fact was published. For a late subscriber that needs the current value, expose a [state](state.md) as well.

## Control availability and admission

Enable `whyNot: true` on a command, query or stream annotation to generate a `whyNot<Member>()` method. Keep it synchronous and free of side effects. For a command named `set`, the dial uses the value updated by its power listener.

```dart
@override
String? whyNotSet() => on ? null : 'it is off';
```

Returning a reason makes the command unavailable. Returning `null` lets the request proceed to further checks. A guard can then decide using the specific caller and validated arguments.

```dart
guard(
  id: 'gentle',
  word: DialCommand.set,
  check: (call) => call.params.to > 10 && call.by.kind != 'admin'
      ? 'too far for ${call.by}'
      : null,
);
```

Use `guardAll` for a rule shared by every command served by the same participant, including commands of sibling owners. It receives the command address and a parameter map because the signatures can differ.

```dart
guardAll(
  id: 'no-agents',
  check: (call) =>
      call.by.kind == 'agent' ? 'no agent calls ${call.command}' : null,
);
```

A guard refusal occurs before the handler runs. If a device fails during the handler, `failCall(reason)` ends the call with `CallFailed`. See [automatic validation](validation.md) and [call outcomes](outcomes.md) for the other stages.

## Work inside a handler

| Helper | Use it for |
|---|---|
| `by` | Read the principal behind the current call or heard fact. It is null outside that context. |
| `expired` | Check cancellation or a deadline after an await. Pass the token as `cancel:` to nested calls. It is null outside a call. |
| `now` | Read the participant’s clock once attached. A remote owner uses its local clock. |
| `apart` | Start independent work, such as a timer, outside the current call’s causal context. |
| `batch` | Publish several synchronous writes together. If the callback throws, the staged Parlance writes are discarded. External effects remain. |
| `once` | Give a fact a stable ID so the host can drop duplicate publications within its deduplication window. |

Cancellation is cooperative. A caller can stop waiting while the handler continues. Check `expired?.isCancelled` before starting further work. Completed writes remain in effect.

For a device event delivered twice, wrap the fact publication itself in `once`.

```dart
bool ring(String id, String who) => once(
  id: id,
  say: () => rang.say(who: who),
);
```

The callback executes on each attempt. Keep side effects such as billing outside it. A duplicate returns `false` locally. Across a connection the host drops the duplicate and the sender still gets `true`.

## Attach and clean up

Most owners can use the generated writers and clients directly. For tooling that needs the participant itself, also import `package:parlance/tools.dart` with `show OwnerParticipant`. This extension provides `whenAttached` and `participant`.

```dart
whenAttached((_) => order.add('attached'));
onDispose(() => order.add('gone'));
```

1. **Construct.** Register callbacks. Reading `participant` directly before attachment throws.
2. **Attach.** Parlance defines this owner’s words, then runs its queued `whenAttached` callbacks. Registering one after attachment invokes it immediately. Other owners may still be attaching.
3. **Sync.** Once the group is attached, Parlance publishes staged initial state and runs the registered pulls. Use this stage when your model already contains data.
4. **Withdraw.** Parlance releases registered handles in reverse order. Use `onDispose` to cancel timers or release resources the owner created. Cleanup callbacks are synchronous. Arrange any awaited shutdown in the surrounding session. Create a fresh owner instance to attach again.

Run `fvm dart test test/owners` from `packages/parlance` to exercise these examples. For a larger example, see [the notebook adapter](model.md) and [the pin board’s guards](owners.md).
