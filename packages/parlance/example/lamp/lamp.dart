import 'package:parlance/schema.dart';

part 'lamp.g.dart';

@Vocabulary('lamp')
abstract class Lamp {
  @StateWord('on')
  bool get on;

  @CommandWord('set_power', callers: Callers.anyone)
  void setPower({required bool enabled});
}
