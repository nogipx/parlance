# parlance_generator

Generate a typed client and owner from one Dart vocabulary. The generated code imports its runtime types through `package:parlance/schema.dart`. Consumers of a vocabulary package can use the generated part you ship with it.

## Install

This example uses a project named `player_demo`. If you already have a project, skip the first two commands and use its package name in the import below.

```bash
dart create -t console player_demo
cd player_demo
dart pub add 'parlance:^0.4.2'
dart pub add --dev 'parlance_generator:^0.4.0' build_runner
```

## Declare the words

Create `lib/player.dart`. The example allows any participant to adjust the volume. In an application, choose callers that match your access policy.

```dart
import 'package:parlance/schema.dart';

part 'player.g.dart';

@Vocabulary('player')
abstract class Player {
  @StateWord('volume')
  @Range(min: 0, max: 100)
  int get volume;

  @CommandWord('set_volume', callers: Callers.anyone)
  void setVolume({@Range(min: 0, max: 100) required int volume});

  @FactWord('clipped')
  void clipped({required int volume});
}
```

Run `dart run build_runner build` from the project root. Repeat after changing the vocabulary. The generated `player.g.dart` contains `PlayerOwnerBase`, `IPlayerClient`, the typed words and `PlayerVocabulary.definition`.

## Implement and call the owner

Save this program as `bin/player.dart` and run `dart run bin/player.dart`.

```dart
import 'package:parlance/app.dart';
import 'package:player_demo/player.dart';

final class Deck extends PlayerOwnerBase {
  Deck() {
    volume.set(50);
  }

  @override
  void setVolume({required int volume}) {
    this.volume.set(volume);
    if (volume > 90) clipped.say(volume: volume);
  }
}

Future<void> main() async {
  final host = Host();
  const target = Principal('device', 'deck');
  try {
    host.participant(target, owners: [Deck()]);
    final user = host.participant(const Principal('user', 'ann'));
    final player = IPlayerClient(participant: user, target: target);
    final clipped = player.clipped.payloads.first;
    await player.setVolume(volume: 95);
    print(player.volume.value);
    print((await clipped).volume);
  } finally {
    await host.dispose();
  }
}
```

Both lines print `95`. The first reads the current state. The second reads the fact emitted on each request above 90. Subscribe before calling the command so you receive the live event.

## Evolve the contract

The Dart member `setVolume` maps to the portable name `player.set_volume`. To serve an incompatible contract beside it, keep the old declaration and give a second Dart method the annotation `@CommandWord('set_volume', version: 2, callers: Callers.anyone)`. This creates `player.set_volume.v2`.

A generated client reports the vocabulary it was built against. Inspect `player.mismatches` for differences from the live target. The generator reads the vocabulary package name and version from its pubspec for `PlayerVocabulary.definition.from`.

See the [word version guide](https://github.com/nogipx/parlance/blob/main/website/pages/versioning.md) and [release schema checks](https://github.com/nogipx/parlance/blob/main/website/pages/releases.md).
