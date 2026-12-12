# Control access

Let a visitor see the lamp while only residents can switch it. The host can change permissions while the owner stays attached.

## Restrict a publication

In the [lamp program](quickstart.md), add this before calling the command. Ann remains allowed because her principal is `resident/ann`.

```dart
final power = WordAddress(kitchen, LampCommand.setPower.name);
host.setAccess(
  address: power,
  access: WordAccess(callers: Callers.only(['resident'])),
);
final bob = host.participant(const Principal('guest', 'bob'));
final visitor = ILampClient(participant: bob, target: kitchen);
print(visitor.status(LampCommand.setPower));
```

Bob’s status is a `WordNotPermitted` object. The example prints `notPermitted`. Use `host.clearAccess(address: power)` to restore the annotation. A supplied selector map replaces that field entirely. Use `readers` for states, facts and server streams. Use `callers` for commands, queries, client streams and bidirectional streams. An override with the wrong field for a published word throws `ArgumentError`.

## Limit one participant

For a plugin that needs only the current value, configure its whole principal **before** creating the participant or serving the session. This also covers its owners.

```dart
const panel = Principal('plugin', 'panel');
host.setParticipantAccess(panel, allowed: {
  WordAddress(kitchen, LampState.on.name): WordRole.state,
});
final display = host.participant(panel);
final reader = ILampClient(participant: display, target: kitchen);
print(reader.status(LampCommand.setPower));
```

The role and exact address must match, and the publisher must allow access too. An empty map denies all foreign words. Clearing the policy restores publisher rules. The policy survives reconnects to the same host until you clear it or dispose of the host. Revocation ends affected streams, while a handler already running may finish.

## Reserve an identity

When only one part of your host should register a particular principal, create the host with a private authority object. This replaces the original host construction.

```dart
final authority = Object();
const manager = Principal('module', 'manager');
final host = Host(
  reservedPrincipal: (who) => who == manager,
  registrationAuthority: authority,
);
host.registerParticipant(manager, registrationAuthority: authority);
```

Ordinary registration of that principal now throws `StateError`. For remote registration use `host.serveParticipant` with the same object. Authenticate the connection in your application before assigning the remote principal. The authority object controls registration inside the host. Keep the authority inside the host process.

## Diagnose unexpected calls

`Access.warn` allows the interaction and reports a warning to the developer. Use it to find dependencies before tightening a policy. The [access example](https://github.com/nogipx/parlance/blob/main/packages/parlance/example/access.dart) listens to warnings, restricts a running house and restores its rule.
