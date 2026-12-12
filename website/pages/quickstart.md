# Your first command

Build a lamp with a single switch. You’ll define its vocabulary, implement the owner and turn on the light from a second participant. The program prints `true`.

## Create a Dart project

Use a Dart SDK compatible with your generator and build_runner. These commands start from an empty console application.

```bash
dart create -t console-simple lamp_demo
cd lamp_demo
dart pub add 'parlance:^0.4.2'
dart pub add --dev 'parlance_generator:^0.4.0' build_runner
```

## Define the vocabulary

Create **lib/lamp.dart**. The state answers “is it on?” The command asks the lamp to change that answer. The example allows any participant to operate the switch.

```dart
import 'package:parlance/schema.dart';

part 'lamp.g.dart';

@Vocabulary('lamp')
abstract class Lamp {
  @StateWord('on')
  bool get on;

  @CommandWord('set_power', callers: Callers.anyone)
  void setPower({required bool enabled});
}
```

## Generate the client

Run this from the project root. Repeat after changing the vocabulary. The generated part contains both sides of the contract, including `LampOwnerBase` and `ILampClient`.

```bash
dart run build_runner build
```

## Implement the owner

Replace **bin/lamp_demo.dart** with the following program. The constructor publishes the initial value when the host attaches the owner. Only the owner has a setter.

```dart
import 'package:lamp_demo/lamp.dart';
import 'package:parlance/app.dart';

final class KitchenLamp extends LampOwnerBase {
  KitchenLamp() {
    on.set(false);
  }

  @override
  void setPower({required bool enabled}) {
    on.set(enabled);
  }
}

Future<void> main() async {
  final host = Host();
  const kitchen = Principal('room', 'kitchen');
  try {
    host.participant(kitchen, owners: [KitchenLamp()]);
    final ann = host.participant(const Principal('resident', 'ann'));
    final lamp = ILampClient(participant: ann, target: kitchen);
    await lamp.setPower(enabled: true);
    await ann.settle();
    print(lamp.on.value);
  } finally {
    await host.dispose();
  }
}
```

## Run and verify

```bash
dart run bin/lamp_demo.dart
```

Change `enabled: true` to `enabled: false` and run again. The output follows the request. Now change **only the client target** to `const Principal('room', 'hall')`. The command fails because nobody owns a lamp there. Restore the kitchen target before continuing.

If Dart cannot resolve `LampOwnerBase`, check the filename in the part directive and the first generator error. An absent generated part can cause many follow-on errors.
