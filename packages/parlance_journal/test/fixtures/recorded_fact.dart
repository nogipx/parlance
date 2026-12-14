import 'package:parlance/tools.dart';

JournalFact fact(
  int n, {
  Object? payload = 'secret',
  String word = 'a.event',
  DateTime? at,
}) => JournalFact(
  FactMessage(
    seq: n,
    id: 'f$n',
    fact: word,
    payload: payload,
    cause: Cause(
      const Principal('test'),
      conversation: n.isOdd ? 'odd' : 'even',
    ),
    at: at ?? DateTime.now().toUtc(),
  ),
  epoch: 'run',
  n: n,
);
