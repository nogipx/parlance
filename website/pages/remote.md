# Connect over RPC

Move Ann to the other end of an in-memory RPC connection. The kitchen lamp and its generated client stay exactly as they were.

## Connect the caller

Add `rpc_dart` as a direct dependency with `dart pub add 'rpc_dart:^7.2.0'` and import `package:rpc_dart/rpc_dart.dart`. Replace the block starting at `final ann` in the [quickstart](quickstart.md) through the print statement. Keep the outer host cleanup.

```dart
final (a, b) = RpcChannelTransport.pair();
final server = RpcPeerEndpoint(transport: a);
host.serve(const Principal('resident', 'ann'), server);
server.start();
final endpoint = RpcPeerEndpoint(transport: b)..start();
try {
  final ann = await Host.joinEndpoint(endpoint);
  try {
    final lamp = ILampClient(participant: ann, target: kitchen);
    await lamp.setPower(enabled: true);
    print(lamp.on.value);
  } finally {
    await ann.dispose();
  }
} finally {
  await endpoint.close();
  await server.close();
}
```

Expect `true` again. The call crosses the RPC boundary and waits for the caller’s view to catch up with the write while connected.

## Connect an owner

To move the lamp instead, remove the local kitchen registration. Serve the kitchen principal with `vocabularies: [LampVocabulary.definition]`. On the other side, join and run `await guest.attach([KitchenLamp()])`. Keep Ann local. Await attachment before issuing the first command.

## Plan for disconnection

Use `Host.joinEndpoint` when the runtime supplies an existing endpoint. Its lifetime belongs to you. Use `Host.join(connection)` with a reconnecting RPC client connection to rejoin after an interruption. Listen to `errors` for failures. Host tools can import `package:parlance/tools.dart` and check `ann.raw.synced` before presenting cached values as current.

Both peers must support protocol 2 and its required features. A protocol mismatch needs compatible builds. Retrying the same handshake cannot fix it. For an interrupted command, see [call outcomes](outcomes.md).
