import 'package:parlance/schema.dart';

part 'board_words.g.dart';

@Vocabulary('board')
abstract class Board {
  @StateWord('pinned')
  String get pinned;

  @StateWord('latest')
  String get latest;

  @CommandWord('pin')
  void pin({required String noteId});

  @CommandWord('clear', whyNot: true)
  void clear();
}
