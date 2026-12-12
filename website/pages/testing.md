# Test a module

Prove that a resident can change the lamp across a real serialization boundary. TestHost supplies an in-memory RPC connection and records the owner’s writes.

## Run a test

In the [lamp project](quickstart.md), run `dart pub add --dev test`. Create **test/lamp_test.dart**. The relative import reuses the owner from the tutorial. In a larger app move the owner into its own library.

```dart
import 'package:lamp_demo/lamp.dart';
import 'package:parlance/app.dart';
import 'package:parlance/testing.dart';
import 'package:test/test.dart';

import '../bin/lamp_demo.dart' show KitchenLamp;

void main() {
  test('a remote resident switches on the kitchen lamp', () async {
    final host = TestHost();
    addTearDown(host.dispose);
    const kitchen = Principal('room', 'kitchen');
    host.participant(kitchen, owners: [KitchenLamp()]);
    final ann = await host.join(const Principal('resident', 'ann'));
    final lamp = ILampClient(participant: ann, target: kitchen);

    await lamp.setPower(enabled: true);
    await host.settle();

    expect(lamp.on.value, isTrue);
    expect(host.written(LampState.on, target: kitchen), [false, true]);
    expect(host.errors, isEmpty);
  });
}
```

Run `dart test test/lamp_test.dart`. The two assertions on state check both what Ann sees and what the owner actually wrote. Replace `await host.join` with `host.participant` to run the same scenario locally.

## Stand in for a dependency

When testing a screen controller, leave out the real lamp. Register `host.standInCommand(LampCommand.setPower, target: kitchen)` and inspect the returned object’s `params` after the controller acts. This checks which command it sent without testing device behavior.

## Wait for the right event

Use `host.settle()` for queued work, listener delivery and RPC replies. Advance a controlled clock for timers. An arbitrary sleep can hide the difference between delayed work and a missing subscription.
