import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:parlance/tools.dart';
import 'package:parlance_links/parlance_links.dart';
import 'package:test/test.dart';

import 'links_test.dart' show Bench, house, plug, pump;

const level = StateWordOf('st.level', PlainShape(IntType()));

enum _Fact implements IFactWord<int> {
  number;

  @override
  String get name => 'st.number';
  @override
  Shape<int> get shape => const PlainShape(IntType());
}

typedef _Params = ({int n});

enum _Command implements ICommandWord<_Params, void> {
  note;

  @override
  String get name => 'st.note';
  @override
  RecordShape<_Params> get params => RecordShape(
    const {'n': Part(PlainShape(IntType()))},
    to: (v) => {'n': v.n},
    from: (m) => (n: m['n']! as int),
  );
  @override
  Shape<void>? get returns => null;
}

void main() {
  test('revocation invalidates a delayed event even after access returns', () {
    fakeAsync((time) {
      final b = Bench();
      final number = b.s.defineFact(
        FactDescriptor('st.number', type: const IntType()),
      );
      final skips = <LinkSkip>[];
      final links = Links(b.p, onSkip: skips.add);
      const delay = Duration(seconds: 1);
      links.install([
        Rule.on(
          house,
          _Fact.number,
          id: 'later',
        ).debounce(delay).call(house, _Command.note.from((n) => (n: n))),
      ]);
      number.say(5);
      time.flushMicrotasks();
      b.host.setParticipantAccess(
        plug,
        allowed: {WordAddress(house, 'st.note'): WordRole.command},
      );
      b.host.clearParticipantAccess(plug);
      time.elapse(delay);
      expect(b.notes, isEmpty);
      expect(skips.single.reason, SkipReason.accessChanged);
      number.say(6);
      time.elapse(delay);
      expect(b.notes.single.params['n'], 6);
      unawaited(links.dispose());
      unawaited(b.dispose());
      time.flushMicrotasks();
    });
  });

  test(
    'typed facts retain identity and run ordered commands as the rule',
    () async {
      final b = Bench();
      addTearDown(b.dispose);
      final number = b.s.defineFact(
        FactDescriptor('st.number', type: const IntType()),
      );
      final rule = Rule.on(house, _Fact.number, id: 'notes')
          .when((n) => n > 0)
          .call(house, _Command.note.from((n) => (n: n)))
          .call(house, _Command.note.from((n) => (n: n + 1)));
      b.links.install([rule]);
      expect(() => b.links.install([rule, rule]), throwsArgumentError);
      number.say(-1);
      number.say(5, id: 'five');
      await pump();
      expect(b.notes.map((e) => e.params['n']), [5, 6]);
      for (final n in b.notes) {
        expect(n.cause.by, plug);
        expect(n.cause.parent, 'house/st.number#five');
      }
      b.links.install([]);
      number.say(7);
      await pump();
      expect(b.notes, hasLength(2));
    },
  );

  test('state changes debounce, skip snapshots and cancel on withdrawal', () {
    fakeAsync((time) {
      final b = Bench();
      b.level.set(1);
      const delay = Duration(seconds: 1);
      b.links.install([
        Rule.changes(house, level, id: 'save')
            .debounce(delay)
            .call(house, _Command.note.from((value) => (n: value))),
      ]);
      time.elapse(delay);
      expect(b.notes, isEmpty);
      b.level.set(2);
      time.elapse(const Duration(milliseconds: 500));
      b.level.set(3);
      time.elapse(const Duration(milliseconds: 900));
      expect(b.notes, isEmpty);
      time.elapse(delay);
      expect(b.notes.single.params['n'], 3);
      b.level.set(4);
      time.flushMicrotasks();
      b.level.remove();
      time.elapse(delay);
      b.level.set(5);
      time.flushMicrotasks();
      b.level.set(6);
      time.flushMicrotasks();
      b.links.install([]);
      time.elapse(delay);
      expect(b.notes, hasLength(1));
      unawaited(b.dispose());
      time.flushMicrotasks();
    });
  });

  test(
    'latest keeps one pending call without cancelling active work',
    () async {
      final b = Bench();
      addTearDown(b.dispose);
      final number = b.s.defineFact(
        FactDescriptor('st.number', type: const IntType()),
      );
      final gate = Completer<void>();
      final values = <int>[];
      b.s.defineCommand(
        CommandDescriptor(
          'st.slow',
          callers: Callers.anyone,
          params: _Command.note.params.type,
        ),
        (c) async {
          values.add(c.params['n']! as int);
          await gate.future;
        },
      );
      final skips = <LinkSkip>[];
      final links = Links(b.p, onSkip: skips.add);
      addTearDown(links.dispose);
      await links.load([
        {
          'id': 'last',
          'mode': 'latest',
          'when': {'fact': 'house/st.number'},
          'do': {
            'call': 'house/st.slow',
            'params': {'n': r'$trigger'},
          },
        },
      ]);
      number.say(1);
      await pump();
      number.say(2);
      number.say(3);
      await pump();
      expect(values, [1]);
      expect(skips.single.reason, SkipReason.superseded);
      gate.complete();
      await pump();
      expect(values, [1, 3]);
    },
  );

  test('one state feedback chain consumes one conversation budget', () async {
    final b = Bench();
    addTearDown(b.dispose);
    var count = 0;
    b.level.set(0);
    b.s.defineCommand(CommandDescriptor('st.inc', callers: Callers.anyone), (
      call,
    ) {
      if (++count < 8) b.level.set(count + 1);
    });
    final links = Links(
      b.p,
      conversationLimit: 2,
      onError: (e, _) => b.errors.add(e),
    );
    addTearDown(links.dispose);
    await links.load([
      {
        'id': 'loop',
        'mode': 'queue',
        'when': {'state': 'house/st.level'},
        'do': {'call': 'house/st.inc'},
      },
    ]);
    await pump();
    b.level.set(1);
    await pump();
    expect(count, 2);
    expect(b.errors.single, isA<StateError>());
  });

  test(
    'a broken JSON mapping or inaccessible condition cannot disable siblings',
    () async {
      final b = Bench();
      addTearDown(b.dispose);
      b.s
          .defineState(
            StateDescriptor(
              'st.secret',
              type: const BoolType(),
              readers: const Callers({'house': Access.allow}),
            ),
          )
          .set(true);
      const trigger = {'fact': 'house/st.said'};
      const action = {'call': 'house/st.note'};
      await b.links.load([
        {'id': 'typo', 'when': trigger, 'doo': action},
        {
          'id': 'field',
          'when': trigger,
          'do': {
            ...action,
            'params': {'n': r'$trigger.nnn'},
          },
        },
        {
          'id': 'type',
          'when': trigger,
          'do': {
            ...action,
            'params': {'visitor': r'$trigger.n'},
          },
        },
        {
          'id': 'role',
          'when': trigger,
          'do': {'call': 'house/st.level'},
        },
        {
          'id': 'secret',
          'when': trigger,
          'only': {'state': 'house/st.secret', 'is': true},
          'do': action,
        },
        {'id': 'good', 'when': trigger, 'do': action},
      ]);
      expect(b.links.problems.map((p) => p.link), [
        'typo',
        'field',
        'type',
        'role',
        'secret',
      ]);
      b.said.say({'n': 7});
      await pump();
      expect(b.notes, hasLength(1));
    },
  );
}
