# What is Parlance?

Parlance gives Dart modules a shared language. A screen can ask a kitchen lamp to turn on, watch its state and find out why a request failed, even when the lamp runs in another process.

[lamp]

[Open the playground](playground.md) to switch callers, change access and inspect the journal. This lamp runs the [Dart tutorial](quickstart.md) in your browser.

## Follow one command

A resident taps the switch. The generated client sends `lamp.set_power` to `room/kitchen`. The host checks the resident’s permissions. The lamp owner decides what to do and publishes `lamp.on`. Every subscribed screen can now show the same state.

The vocabulary is the only code the two sides need to share. Moving the resident to a remote session changes how you connect the participant. The call stays the same.

## When to use Parlance

Use it when several modules share state, when different users have different rights, or when a plugin needs a typed way to interact with its host. The host can explain which request caused a change.

For a private helper with one caller, a Dart method is usually enough. A vocabulary earns its place when the boundary needs an owner, a policy or an independent lifecycle.

## Word contracts

Choose a [word type](words.md) and declare its schema. Parlance [validates values automatically](validation.md) and [detects incompatible clients](mismatches.md). When a change would break existing callers, [serve both versions](versioning.md) and [compare schemas before release](releases.md).

## Build Field Notes

[Run the Flutter app](fieldnotes.md) and follow a note from a BLoC to a second module that pins it automatically. Trace the call from the editor through the rule to the pin board.

## Find your path

- **Building a module?** Start with [your first command](quickstart.md), then [watch a state](state.md) and [connect owner hooks](hooks.md).
- **Hosting plugins?** [Limit a participant’s access](access.md) before you [connect it over RPC](remote.md).
- **Investigating a failure?** Check [call outcomes](outcomes.md) and [trace the write](diagnostics.md).
