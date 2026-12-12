import 'package:parlance/schema.dart';
import 'package:parlance/testing.dart';
import 'package:parlance/tools.dart';
import 'package:test/test.dart';
import 'package:parlance/src/registry/registry.dart' show RawRegistry;
import 'package:parlance/src/participant/local.dart' show Participants;

part 'owner_group_test.g.dart';

const me = Principal('host');

@Vocabulary('a')
abstract class A {
  @StateWord('level')
  int get level;
}

@Vocabulary('b')
abstract class B {
  @StateWord('level')
  int get level;
}

@Vocabulary('c')
abstract class C {
  @StateWord('level')
  int get level;
}

/// Writes [value] to its level whenever it is synced, or throws when
/// [fails]; [defineFails] fails it as it is attached.
mixin _Level {
  bool fails = false;
  int value = 0;

  Single<int> get level;

  void pull() {
    level.set(value);
    if (fails) throw StateError('cannot sync');
  }
}

final class LevelA extends AOwnerBase with _Level {
  LevelA({bool defineFails = false}) {
    follow(pull: pull);
    if (defineFails) whenAttached((_) => throw StateError('cannot define'));
  }
}

final class LevelB extends BOwnerBase with _Level {
  LevelB({bool defineFails = false}) {
    follow(pull: pull);
    if (defineFails) whenAttached((_) => throw StateError('cannot define'));
  }
}

final class LevelC extends COwnerBase with _Level {
  LevelC() {
    follow(pull: pull);
  }
}

void main() {
  late Registry r;
  setUp(() => r = Registry());
  tearDown(() => r.dispose());

  /// The participant of [owners].
  LocalParticipant mix(List<IOwner> owners) =>
      r.participant(me, owners: owners);

  test(
    'a failing cleanup releases siblings and the vocabulary before throwing',
    () {
      final order = <String>[];
      final error = StateError('device failed to close');
      final a = LevelA()
        ..onDispose(() => order.add('a'))
        ..onDispose(() => throw StateError('later failure'));
      final b = LevelB()
        ..onDispose(() => order.add('b'))
        ..onDispose(() => throw error);
      final p = mix([a, b]);
      expect(p.dispose, throwsA(same(error)));
      expect(order, ['b', 'a']);
      expect(r.stateDescriptor('host/a.level'), isNull);
      expect(r.stateDescriptor('host/b.level'), isNull);
      expect(() => b.participant, throwsStateError);
      p.dispose();
      expect(order, ['b', 'a']);
      mix([LevelA(), LevelB()]);
    },
  );

  test(
    'host shutdown continues across participants after a hook fails',
    () async {
      final errors = <Object>[];
      final registry = Registry(onError: (e, _) => errors.add(e));
      final error = StateError('cleanup failed');
      final first = LevelA();
      registry.participant(me, owners: [first]);
      registry.participant(
        const Principal('other'),
        owners: [LevelB()..onDispose(() => throw error)],
      );
      await registry.dispose();
      expect(errors, [error]);
      expect(() => first.participant, throwsStateError);
    },
  );

  test('remote disposal finishes withdrawal even when a hook fails', () async {
    final host = TestHost();
    addTearDown(host.dispose);
    final p = await host.join(me, vocabularies: [AVocabulary.definition]);
    final error = StateError('cleanup failed');
    final a = LevelA()..onDispose(() => throw error);
    await p.attach([a]);
    expect(host.registry.stateDescriptor('host/a.level'), isNotNull);
    await expectLater(p.dispose(), throwsA(same(error)));
    expect(host.registry.stateDescriptor('host/a.level'), isNull);
    expect(() => a.participant, throwsStateError);
    await p.dispose();
  });

  test('failed initial sync rolls back only the new remote owners', () async {
    final host = TestHost();
    addTearDown(host.dispose);
    final p = await host.join(
      me,
      vocabularies: [
        AVocabulary.definition,
        BVocabulary.definition,
        CVocabulary.definition,
      ],
    );
    final existing = LevelA();
    await p.attach([existing]);
    final broken = LevelB()..fails = true;
    final sibling = LevelC();
    await expectLater(
      p.attach([sibling, broken]),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', 'cannot sync'),
      ),
    );
    expect(host.registry.stateDescriptor('host/b.level'), isNull);
    expect(host.registry.stateDescriptor('host/c.level'), isNull);
    expect(() => broken.participant, throwsStateError);
    expect(() => sibling.participant, throwsStateError);
    existing.value = 42;
    p.sync();
    await p.settle();
    expect(host.registry.read('host/a.level'), 42);
    await p.attach([LevelB(), LevelC()]);
    expect(host.registry.read('host/b.level'), 0);
    expect(host.registry.read('host/c.level'), 0);
  });

  test('an owner whose sync throws writes nothing; the others write what '
      'they have', () {
    final good = LevelA();
    final bad = LevelB();
    final p = mix([good, bad]);
    good.value = 1;
    bad
      ..value = 1
      ..fails = true;
    expect(p.sync, throwsStateError);
    expect(r.read('host/a.level'), 1);
    expect(r.read('host/b.level'), 0);
  });

  test('owners are attached all or none, and the participant goes with '
      'them', () {
    expect(() => mix([LevelA(), LevelB(defineFails: true)]), throwsStateError);
    expect(r.stateDescriptor('host/a.level'), isNull);
    expect(r.stateDescriptor('host/b.level'), isNull);
    mix([LevelA()]);
    expect(r.read('host/a.level'), 0, reason: 'its principal and a are free');
  });

  test(
    'an owner attached elsewhere is refused before anything is attached',
    () {
      final twice = LevelA();
      mix([twice]);
      expect(
        () =>
            r.participant(const Principal('other'), owners: [LevelC(), twice]),
        throwsStateError,
      );
      expect(r.stateDescriptor('host/c.level'), isNull);
      expect(r.stateDescriptor('host/a.level'), isNotNull);
    },
  );
}
