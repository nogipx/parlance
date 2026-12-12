# Playground

Run a command as Ann, then switch to Bob and try again. Both clients talk to the same lamp. Watch what reaches the owner.

[lamp]

[controls]

## Try three experiments

- **Refuse a guest.** Select Bob and keep “Residents only”. Try the switch. Look for `notPermitted` in the result. Change the policy to “Everyone” and retry. The owner now handles the command.
- **Repeat a write.** As Ann, send `{"enabled": true}` twice with “Run JSON”. Both commands can succeed, but a second identical value produces no new state change.
- **Break the contract.** Choose “Try invalid input”, then run the JSON. The string `"yes"` fails the boolean check. Reset the input to send a valid value. Malformed JSON stops at the parser before the host sees it.

## What runs here

The switch uses the generated Dart client. The code below the switch shows the next call. The JSON editor sends parameters through `participant.raw.call` to the same address. This lets you try values the typed client would reject at compile time.

Ann runs locally. Selecting Bob opens a real RPC session over a pair of in-memory transports inside this tab. The selected policy controls only the command. Both participants can read the state. The lamp follows `lamp.on.changes` on Ann’s side, even when Bob sends the request.

The journal shows the latest 60 entries from `host.registry.journal`. Clearing the view leaves the host running. Reload to create a fresh host. This page runs compiled Dart with a fixed vocabulary. You can edit the command payload and policy here. To edit the Dart source, follow [your first command](quickstart.md).

[Read the browser integration](https://github.com/nogipx/parlance/blob/main/packages/parlance/example/lamp/playground.dart) or [inspect the lamp owner](https://github.com/nogipx/parlance/blob/main/packages/parlance/example/lamp/main.dart).
