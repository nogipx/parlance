import 'lamp.dart';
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
