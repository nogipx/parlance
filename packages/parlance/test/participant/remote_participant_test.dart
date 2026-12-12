import 'dart:async';

import 'package:parlance/schema.dart';
import 'package:parlance/tools.dart';
import 'package:parlance/src/remote/contract.dart'
    show parlanceProtocol, parlanceFeatures;
import 'package:parlance/src/remote/participant.dart' show checkProtocol;
import 'package:rpc_dart/rpc_dart.dart';
import 'package:test/test.dart';

import 'package:parlance/src/registry/registry.dart' show RawRegistry;
import 'package:parlance/src/participant/local.dart' show Participants;

part 'remote_participant_test.g.dart';

const kittens = Principal('plugin', 'kittens');
const crew = Principal('user', 'local');
const someone = Principal('visitor', 'v1');

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

@Vocabulary('kittens')
abstract class Kittens {
  @StateWord('lamp')
  bool get lamp;

  @CommandWord('turn', callers: Callers({'user': Access.allow}))
  void turn({required bool on});

  @FactWord('purred')
  void purred({required bool on});
}

/// What calls went through its endpoint, both ways.
final class _Seen extends RpcCallObserverInterceptor<String> {
  final calls = <String>[];

  @override
  String onCallStart(RpcCallInfo call, RpcMethodType type) =>
      '${call.direction.name} ${call.methodName}';

  @override
  void onCallEnd(String state, RpcCallOutcome outcome, Duration duration) =>
      calls.add(state);
}

/// One owner's code: the same whether it runs in the host's process or
/// across a connection.
final class Lamps extends KittensOwnerBase {
  Lamps() {
    follow(pull: () => lamp.set(lit));
  }

  bool lit = false;

  @override
  void turn({required bool on}) {
    lit = on;
    lamp.set(lit);
    purred.say(on: on);
  }

  void purr() => purred.say(on: lit);
}

void main() {
  late Registry r;
  RemoteSession? session;
  RpcPeerEndpoint? host;
  RpcClientConnection? connection;

  /// A connection in memory that does not come back once lost: the
  /// factory gives the one transport, and it does not reconnect.
  Future<RemoteParticipant> join({
    Set<String> names = const {'kittens'},
    ParticipantRights rights = ParticipantRights.none,
    WordAccess access = WordAccess.none,
    LogScope? log,
    Iterable<IRpcInterceptor> interceptors = const [],
  }) {
    final (c, s) = RpcChannelTransport.memoryPair();
    final h = host = RpcPeerEndpoint(transport: s);
    session = r
        .participant(
          kittens,
          vocabularies: [for (final n in names) WordSet.open(n)],
          rights: rights,
          access: access,
        )
        .serve(h);
    h.start();
    final link = connection = RpcClientConnection(
      transportFactory: (_) async => c,
      shouldReconnect: (_) => false,
    );
    return RemoteParticipant.join(link, log: log, interceptors: interceptors);
  }

  setUp(() => r = Registry());
  tearDown(() async {
    session?.dispose();
    await connection?.dispose();
    await host?.close();
    (session, connection, host) = (null, null, null);
    await r.dispose();
  });

  test(
    'it is the session\'s principal, in the session\'s vocabularies',
    () async {
      final p = await join();
      expect(p.who, kittens);
      expect(p.vocabularyNames, {'kittens'});
    },
  );

  test('the same owner works across a connection: its command is served, '
      'and what it writes and says follows from the call', () async {
    final lamps = Lamps();
    final p = await join();
    p.attach([lamps]);
    await p.flush();
    expect(r.read('plugin/kittens/kittens.lamp'), false);

    final crewSide = r.participant(crew);
    final done = await GeneratedWords(
      participant: crewSide,
      target: kittens,
    ).command(KittensCommand.turn).call((on: true));
    expect(done.ok, isTrue, reason: '$done');
    expect(r.read('plugin/kittens/kittens.lamp'), true);
    final change = r.lastChange('plugin/kittens/kittens.lamp')!;
    expect(change.cause.by, kittens.ofOwner('kittens'), reason: 'its part');
    expect(change.cause.parent, isNotNull, reason: 'it follows from the call');
    final purr = r.recent('plugin/kittens/kittens.purred').single;
    expect(purr.cause.parent, change.cause.parent);
    expect(
      GeneratedWords(
        participant: p,
        target: kittens,
      ).stateOf(KittensState.lamp).value,
      true,
      reason: 'its own, as it wrote it',
    );
    expect(crewSide.status('plugin/kittens/kittens.turn'), const WordReady());
  });

  test(
    'a group of owners works on a remote participant as on a local one',
    () async {
      final p = await join();
      final lamps = Lamps();
      p.attach([lamps]);
      await p.flush();
      expect(r.read('plugin/kittens/kittens.lamp'), false);
      lamps.lit = true;
      p.sync();
      await p.flush();
      expect(r.read('plugin/kittens/kittens.lamp'), true);
      await p.dispose();
      expect(r.stateDescriptor('plugin/kittens/kittens.lamp'), isNull);
    },
  );

  test('interceptors given to join see the calls its endpoint makes and '
      'those it serves', () async {
    final seen = _Seen();
    final p = await join(interceptors: [seen]);
    p.attach([Lamps()]);
    await p.flush();
    await GeneratedWords(
      participant: r.participant(crew),
      target: kittens,
    ).command(KittensCommand.turn).call((on: true));
    expect(seen.calls, containsAll(['outgoing describe', 'incoming serve']));
  });

  test('a part across a connection acts as itself on the host', () async {
    final p = await join();
    final lamps = Lamps();
    p.attach([lamps]);
    await p.flush();
    final part = kittens.ofOwner('kittens');
    expect(r.lastChange('plugin/kittens/kittens.lamp')!.cause.by, part);

    final records = <CallRecord>[];
    final sub = r.calls.listen(records.add);
    expect(
      (await r.call('plugin/kittens/kittens.turn', {'on': true}, by: crew)).ok,
      isTrue,
    );
    expect(
      r.lastChange('plugin/kittens/kittens.lamp')!.cause.by,
      part,
      reason: 'served',
    );
    expect(r.recent('plugin/kittens/kittens.purred').last.cause.by, part);

    final ui = p.ofOwner('ui');
    final asked = await ui.call('plugin/kittens/kittens.turn', {'on': false});
    await settle();
    expect(asked, isA<CallRefused>(), reason: 'only the user calls it');
    expect(records.last.cause.by, kittens.ofOwner('ui'));
    expect(
      () => ui.call('plugin/kittens/kittens.turn', {}, cause: Cause(part)),
      throwsA(isA<NotPermitted>()),
      reason: 'not as a sibling',
    );

    ui.addGuard('quiet', (_) => 'quiet');
    await p.flush();
    expect(
      (await r.call('plugin/kittens/kittens.turn', {'on': true}, by: crew)).ok,
      isTrue,
      reason: 'ui\'s guard judges ui\'s commands only',
    );
    await sub.cancel();
  });

  test('across a connection a query changes nothing either', () async {
    final p = await join();
    final lamp = GeneratedWords.own(p).state(KittensState.lamp).define()
      ..set(false);
    p.defineQuery(
      QueryDescriptor(
        'plugin/kittens/kittens.count',
        returns: const IntType(),
        askers: Callers.anyone,
      ),
      (_) {
        lamp.set(true);
        return 1;
      },
    );
    await p.flush();
    final out = await r.call('plugin/kittens/kittens.count', {}, by: crew);
    expect(out, isA<CallFailed>());
    expect(out.why, contains('plugin/kittens/kittens.count is a query'));
    await p.flush();
    expect(r.read('plugin/kittens/kittens.lamp'), false);
  });

  test('what it writes in one turn is one tick', () async {
    final p = await join();
    final lamp = GeneratedWords.own(p).state(KittensState.lamp).define();
    await p.flush();
    final ticks = <Tick>[];
    final sub = r.ticks.listen(ticks.add);
    lamp
      ..set(true)
      ..set(false)
      ..set(true);
    await p.flush();
    await settle();
    expect(ticks, hasLength(1));
    expect(r.read('plugin/kittens/kittens.lamp'), true);
    await sub.cancel();
  });

  test(
    'outside its vocabularies it is refused at once; what the host refuses '
    'comes after, to its errors, told by the time its flush completes',
    () async {
      final p = await join(
        rights: ParticipantRights(
          define: (call) => call.role == WordRole.fact ? 'no facts' : null,
        ),
      );
      expect(
        () => p.defineState(StateDescriptor('cart.x', type: const BoolType())),
        throwsA(isA<NotPermitted>()),
      );
      final errors = <ParticipantError>[];
      p.errors.listen(errors.add);
      GeneratedWords.own(p).fact(KittensFact.purred).define();
      await p.flush();
      expect(errors.single.code, ParticipantErrorCode.notPermitted);
      expect(errors.single.why, 'no facts');
      expect(r.factDescriptor('plugin/kittens/kittens.purred'), isNull);
    },
  );

  test('a call it serves is a span in the host\'s trace, and how it goes '
      'is told', () async {
    final logs = LogController();
    final records = <LogRecord>[];
    logs.stream.listen(records.add);
    await r.dispose();
    r = Registry(log: logs.scope('host'));
    final p = await join(log: logs.scope('kittens'));
    p.attach([Lamps()]);
    await p.flush();
    expect(
      (await r.call('plugin/kittens/kittens.turn', {'on': true}, by: crew)).ok,
      isTrue,
    );
    await settle();
    final spans = records.whereType<LogSpan>();
    final there = spans.singleWhere((s) => s.scope == 'kittens.calls');
    final here = spans.singleWhere((s) => s.scope == 'host.calls');
    expect(there.name, 'plugin/kittens/kittens.turn');
    expect(there.traceId, here.traceId);
    expect(there.parentSpanId, here.spanId, reason: 'a child across it');
    final told = records.whereType<LogEvent>().map((e) => e.message);
    expect(told, contains('joined'));
    expect(told, contains('session opened'));
    logs.dispose();
  });

  test('its guard is asked in its turn', () async {
    final p = await join();
    var served = 0;
    GeneratedWords.own(p)
        .command(KittensCommand.turn)
        .serve((_) => served++, callers: Callers.only(['user']));
    p.addGuard(
      'night',
      (c) => c.params['on'] == true ? 'the kittens sleep' : null,
    );
    await p.flush();

    final denied = await r.call('plugin/kittens/kittens.turn', {
      'on': true,
    }, by: crew);
    expect(denied, isA<CallRefused>());
    expect((denied as CallRefused).code, Refusal.denied);
    expect(denied.why, 'the kittens sleep');
    expect(denied.guard, 'plugin/kittens#night');
    expect(served, 0, reason: 'denied before the handler');
    expect(
      (await r.call('plugin/kittens/kittens.turn', {'on': false}, by: crew)).ok,
      isTrue,
    );
    expect(served, 1);
  });

  test('a command\'s availability follows what its check reads', () async {
    final p = await join();
    final lamp = GeneratedWords.own(p).state(KittensState.lamp).define()
      ..set(false);
    GeneratedWords.own(p)
        .command(KittensCommand.turn)
        .serve(
          (_) {},
          callers: Callers.only(['user']),
          whyNot: () =>
              GeneratedWords(
                    participant: p,
                    target: kittens,
                  ).stateOf(KittensState.lamp).value ==
                  true
              ? 'already on'
              : null,
        );
    await p.flush();
    final crewSide = r.participant(crew);
    expect(crewSide.status('plugin/kittens/kittens.turn'), const WordReady());
    final seen = <WordStatus>[];
    final sub = crewSide
        .statusChanges('plugin/kittens/kittens.turn')
        .listen(seen.add);
    lamp.set(true);
    await p.flush();
    await settle();
    expect(
      crewSide.status('plugin/kittens/kittens.turn'),
      const WordUnavailable('already on'),
    );
    expect(seen.last, const WordUnavailable('already on'));
    await sub.cancel();
  });

  test('it speaks for another only when the host lets it', () async {
    final p = await join(
      rights: ParticipantRights(
        speakFor: (call) => call.by.kind == 'visitor' ? null : 'visitors only',
      ),
    );
    final errors = <ParticipantError>[];
    p.errors.listen(errors.add);
    final purred = GeneratedWords.own(p).fact(KittensFact.purred).define();
    purred.say((on: true), by: someone);
    purred.say((on: false), by: crew);
    await p.flush();
    await settle();
    expect(r.recent('plugin/kittens/kittens.purred').single.cause.by, someone);
    expect(errors.single.why, 'visitors only');
  });

  test('a value its state or fact cannot hold is refused at once, as in '
      'the host\'s process', () async {
    final p = await join();
    final lamp = p.defineState(
      StateDescriptor('plugin/kittens/kittens.lamp', type: const BoolType()),
    );
    final errors = <ParticipantError>[];
    p.errors.listen(errors.add);
    expect(() => lamp.set('on'), throwsA(isA<TypeMismatch>()));
    expect(() => lamp.set(true, key: 'a'), throwsArgumentError);
    final purr = p.defineFact(
      FactDescriptor('plugin/kittens/kittens.purred', type: const BoolType()),
    );
    expect(() => purr.say(1), throwsA(isA<TypeMismatch>()));
    await p.flush();
    await settle();
    expect(errors, isEmpty, reason: 'nothing went to the host');
    expect(r.read('plugin/kittens/kittens.lamp'), isNull);
    expect(r.recent('plugin/kittens/kittens.purred'), isEmpty);
  });

  test('it watches another\'s state through its mirror', () async {
    final owner = r.participant(crew, vocabularies: [WordSet.open('house')]);
    final focus = GeneratedWords.own(owner).state(_Focus.room).define()
      ..set('main');
    final p = await join();
    final seen = <String?>[];
    final sub = GeneratedWords(
      participant: p,
      target: crew,
    ).stateOf(_Focus.room).changes.listen(seen.add);
    await settle();
    focus.set('break');
    await settle();
    expect(seen, ['main', 'break']);
    await sub.cancel();
  });

  test('only a new participant is served, and once', () {
    final (_, srv) = RpcChannelTransport.memoryPair();
    final h = RpcPeerEndpoint(transport: srv);
    addTearDown(h.close);
    final fresh = r.participant(
      kittens,
      vocabularies: [WordSet.open('kittens')],
    );
    final s = fresh.serve(h);
    addTearDown(s.dispose);
    expect(() => fresh.serve(h), throwsStateError, reason: 'served already');
    final used = r.participant(crew, vocabularies: [WordSet.open('crew')]);
    used.defineState(
      StateDescriptor('user/local/crew.ready', type: const BoolType()),
    );
    expect(() => used.serve(h), throwsStateError, reason: 'it did things here');
  });

  test('its access by default is the host\'s, told when it joins', () async {
    final p = await join(access: WordAccess(callers: Callers.only(['user'])));
    expect(p.access.callers?.toJson(), Callers.only(['user']).toJson());
    GeneratedWords.own(p).command(KittensCommand.turn).serve((_) {});
    await p.flush();
    expect(
      r.commandDescriptor('plugin/kittens/kittens.turn')!.callers.toJson(),
      Callers.only(['user']).toJson(),
    );
  });

  test('over an endpoint made elsewhere it is the same participant, and '
      'leaves the endpoint open', () async {
    final (c, srv) = RpcChannelTransport.memoryPair();
    final h = RpcPeerEndpoint(transport: srv);
    final s = r
        .participant(kittens, vocabularies: [WordSet.open('kittens')])
        .serve(h);
    h.start();
    final guest = RpcPeerEndpoint(transport: c)..start();
    final p = await RemoteParticipant.joinEndpoint(guest);
    final lamps = Lamps();
    p.attach([lamps]);
    await p.flush();
    final done = await r.call('plugin/kittens/kittens.turn', {
      'on': true,
    }, by: crew);
    expect(done.ok, isTrue, reason: '$done');
    expect(lamps.lit, isTrue);
    await p.dispose();
    expect(identical(p.endpoint, guest), isTrue);
    s.dispose();
    await guest.close();
    await h.close();
  });

  test('explain and recent answer across a connection as in the host\'s '
      'process', () async {
    final owner = r.participant(crew, vocabularies: [WordSet.open('house')]);
    owner.defineState(
      StateDescriptor(
        'user/local/house.secret',
        type: const TextType(),
        readers: Callers.only(['user']),
      ),
    );
    owner.defineFact(
      FactDescriptor(
        'user/local/house.whisper',
        type: const TextType(),
        readers: Callers.only(['user']),
      ),
    );
    final here = r.participant(kittens.ofOwner('here'));
    final there = await join();
    for (final p in <IParticipant>[here, there]) {
      final none = await p.raw.explain('user/local/house.nothing');
      expect((none.value, none.change), (null, null));
      expect(none.trail, isEmpty);
      await expectLater(
        p.raw.explain('user/local/house.secret'),
        throwsA(isA<NotPermitted>()),
      );
      expect(await p.raw.recent('user/local/house.whisper', 5), isEmpty);
      expect(await p.raw.recent('user/local/house.nothing', 5), isEmpty);
    }
  });

  test('a host gone is told as such, not as the wire\'s error', () async {
    final p = await join();
    session?.dispose();
    await host?.close();
    await settle();
    await expectLater(p.describe(), throwsA(isA<HostUnreachable>()));
  });

  test('a subscription naming more than the host takes is refused, and '
      'the session carries everything instead', () async {
    final (c, srv) = RpcChannelTransport.memoryPair();
    final h = RpcPeerEndpoint(transport: srv);
    final s = r
        .participant(kittens)
        .serve(h, limits: const SessionLimits(subscription: 3));
    h.start();
    final connection = RpcClientConnection(
      transportFactory: (_) async => c,
      shouldReconnect: (_) => false,
    );
    final p = await RemoteParticipant.join(connection);
    final told = <ParticipantError>[];
    p.errors.listen(told.add);
    final watching = [
      for (final name in ['a.x', 'a.y', 'a.z', 'a.w'])
        p.watch(name).listen((_) {}),
    ];
    await settle();
    expect(
      s.states,
      isNull,
      reason: 'refused: everything rather than some of it left out',
    );
    expect(told.single.code, ParticipantErrorCode.overLimit);
    for (final w in watching) {
      await w.cancel();
    }
    await p.dispose();
    await connection.dispose();
    s.dispose();
    await h.close();
  });

  test('its command past the deadline is timedOut, and its late end is '
      'recorded', () async {
    final p = await join();
    final ended = Completer<void>();
    p.defineCommand(
      CommandDescriptor(
        'plugin/kittens/kittens.slow',
        callers: Callers.only(['user']),
        deadline: const Duration(milliseconds: 100),
      ),
      (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        ended.complete();
        return null;
      },
    );
    await p.flush();
    final records = <CallRecord>[];
    r.calls.listen(records.add);
    expect(
      await r.call('plugin/kittens/kittens.slow', {}, by: crew),
      isA<CallTimedOut>(),
    );
    await ended.future;
    await settle();
    expect(
      [for (final c in records) (c.result.runtimeType, c.late)],
      [(CallTimedOut, false), (CallDone<Object?>, true)],
    );
  });

  test('a call that writes what it does not watch answers at once', () async {
    final house = r.participant(crew, vocabularies: [WordSet.open('house')]);
    final focus = house.defineState(
      StateDescriptor('user/local/house.focus', type: const TextType()),
    );
    house.defineCommand(
      CommandDescriptor(
        'user/local/house.show',
        callers: Callers.only(['plugin']),
      ),
      (c) => focus.set('break', cause: c.causeFor(crew)),
    );
    final p = await join();
    final took = Stopwatch()..start();
    expect((await p.call('user/local/house.show', {})).ok, isTrue);
    expect(
      took.elapsedMilliseconds,
      lessThan(500),
      reason: 'not waiting out reach for a tick it is never sent',
    );
  });

  test('a host of another protocol is refused, saying both versions', () {
    expect(
      () => checkProtocol(parlanceProtocol, features: [...parlanceFeatures]),
      returnsNormally,
    );
    expect(
      () => checkProtocol(parlanceProtocol - 1),
      throwsA(
        isA<ProtocolMismatch>().having(
          (e) => '$e',
          'says',
          contains(
            'protocol ${parlanceProtocol - 1}, this participant '
            '$parlanceProtocol',
          ),
        ),
      ),
    );
    expect(() => checkProtocol(null), throwsA(isA<ProtocolMismatch>()));
  });

  test(
    'the current protocol requires every feature and any extra requirements',
    () {
      expect(
        checkProtocol(
          parlanceProtocol,
          features: [...parlanceFeatures, 'later'],
        ),
        {...parlanceFeatures, 'later'},
      );
      expect(
        () => checkProtocol(
          parlanceProtocol,
          features: [...parlanceFeatures],
          requires: {'extra'},
        ),
        throwsA(
          isA<ProtocolMismatch>().having((e) => e.missing, 'missing', {
            'extra',
          }),
        ),
      );
    },
  );

  test('a word it may not read holds back none of the words it watches '
      'after', () async {
    final owner = r.participant(crew, vocabularies: [WordSet.open('house')]);
    owner
        .defineState(
          StateDescriptor(
            'user/local/house.secret',
            type: const TextType(),
            readers: Callers.only(['user']),
          ),
        )
        .set('hush');
    GeneratedWords.own(owner).state(_Focus.room).define().set('main');
    final p = await join();
    final secret = p.watch('user/local/house.secret').listen((_) {});
    await settle();
    final seen = <String?>[];
    final focus = GeneratedWords(
      participant: p,
      target: crew,
    ).stateOf(_Focus.room).changes.listen(seen.add);
    await settle();
    expect(seen, ['main']);
    expect(p.read('user/local/house.secret'), isNull);
    expect(p.status('user/local/house.secret'), const WordNotPermitted());
    await secret.cancel();
    await focus.cancel();
  });

  test('a word it watches before it is there counts once it comes', () async {
    final p = await join();
    final sub = GeneratedWords(
      participant: p,
      target: crew,
    ).stateOf(_Focus.room).changes.listen((_) {});
    await settle();
    expect(r.usesOf('user/local/house.focus'), isEmpty);
    final owner = r.participant(crew, vocabularies: [WordSet.open('house')]);
    GeneratedWords.own(owner).state(_Focus.room).define().set('main');
    await settle();
    expect(r.usesOf('user/local/house.focus').single.listening, 1);
    await sub.cancel();
  });

  test('what it watches is its use of the word, while it watches', () async {
    final owner = r.participant(crew, vocabularies: [WordSet.open('house')]);
    GeneratedWords.own(owner).state(_Focus.room).define().set('main');
    final p = await join();
    final sub = GeneratedWords(
      participant: p,
      target: crew,
    ).stateOf(_Focus.room).changes.listen((_) {});
    await settle();
    final use = r.usesOf('user/local/house.focus').single;
    expect((use.by, use.listening), (kittens, 1));
    await sub.cancel();
    await settle();
    expect(
      r.usesOf('user/local/house.focus').single.listening,
      0,
      reason: 'gone',
    );
  });

  test('old handles cannot write to or withdraw replacement words', () async {
    final p = await join();
    addTearDown(p.dispose);
    final state = StateDescriptor(
      'plugin/kittens/kittens.lamp',
      type: const BoolType(),
    );
    final fact = FactDescriptor(
      'plugin/kittens/kittens.purred',
      type: const BoolType(),
    );
    final oldState = p.defineState(state);
    final oldFact = p.defineFact(fact);
    await p.flush();
    oldState.dispose();
    oldFact.dispose();
    await p.flush();
    p.defineState(state).set(true);
    p.defineFact(fact);
    await p.flush();
    oldState.set(false);
    oldState.remove();
    final sent = oldFact.say(false);
    oldState.dispose();
    oldFact.dispose();
    await p.flush();
    expect(r.read(state.name), isTrue);
    expect(r.factDescriptor(fact.name), isNotNull);
    expect(sent, isFalse);
    expect(r.recent(fact.name), isEmpty);
  });

  for (final remote in [false, true]) {
    test(
      'withdrawn owners cannot act through a replacement (remote: $remote)',
      () async {
        final IRawParticipant p = remote
            ? await join()
            : r.participant(
                kittens,
                vocabularies: [const WordSet.open('kittens')],
              );
        addTearDown(p.dispose);
        final old = p.ofOwner('kittens');
        final pending = old.openStream(
          'plugin/kittens/kittens.events',
          const {},
          const PlainShape(RecordType({})),
          const PlainShape(IntType()),
        );
        old.dispose();
        final current = p.ofOwner('kittens');
        final state = StateDescriptor('kittens.lamp', type: const BoolType());
        expect(() => old.defineState(state), throwsStateError);
        expect(() => old.addGuard('stop', (_) => 'old'), throwsStateError);
        await expectLater(
          Future.sync(() => old.call('plugin/kittens/kittens.turn', {})),
          throwsStateError,
        );
        await expectLater(
          pending,
          emitsError(
            isA<StreamFailure>().having(
              (e) => e.code,
              'code',
              StreamFailureCode.unavailable,
            ),
          ),
        );
        current.defineState(state).set(true);
        await p.settle();
        expect(r.read('plugin/kittens/kittens.lamp'), isTrue);
      },
    );
  }

  test('a pending call stays with its original owner until dispatch', () async {
    final p = await join();
    addTearDown(p.dispose);
    const name = 'plugin/kittens/kittens.turn';
    var calls = 0;
    p.defineCommand(CommandDescriptor(name, callers: Callers.anyone), (_) {
      calls++;
      return null;
    });
    await p.settle();
    final old = p.ofOwner('kittens');
    final pending = old.call(name, {});
    old.dispose();
    final current = p.ofOwner('kittens');
    expect(await pending, isA<CallCancelled>());
    expect(calls, 0);
    expect((await current.call(name, {})).ok, isTrue);
    expect(calls, 1);
  });

  test('a withdrawn owner cannot remove a replacement guard', () async {
    final p = await join();
    addTearDown(p.dispose);
    final old = p.ofOwner('kittens');
    final guard = old.addGuard('stop', (_) => 'old');
    await p.flush();
    old.dispose();
    await p.flush();
    final current = p.ofOwner('kittens');
    const name = 'plugin/kittens/kittens.stop';
    current.defineCommand(
      CommandDescriptor(name, callers: Callers.only(['user'])),
      (_) => null,
    );
    current.addGuard('stop', (_) => 'current');
    await p.flush();
    guard.dispose();
    await p.flush();
    expect((await r.call(name, {}, by: crew)).why, contains('current'));
    old.dispose();
    await p.flush();
    expect(r.commandDescriptor(name), isNotNull);
  });

  test('going, it withdraws its words', () async {
    final p = await join();
    p.attach([Lamps()]);
    await p.flush();
    expect(r.commandDescriptor('plugin/kittens/kittens.turn'), isNotNull);
    await p.dispose();
    expect(r.commandDescriptor('plugin/kittens/kittens.turn'), isNull);
    expect(r.stateDescriptor('plugin/kittens/kittens.lamp'), isNull);
  });
  test('its access by default goes with what it defines', () async {
    final p = await join(
      access: WordAccess(readers: Callers.only(['plugin/kittens'])),
    );
    GeneratedWords.own(p).state(KittensState.lamp).define();
    await p.flush();
    expect(
      r.stateDescriptor('plugin/kittens/kittens.lamp')!.readers!.rules.keys,
      {'plugin/kittens'},
    );
  });

  test('a connection that gives up is told to its errors', () async {
    final p = await join();
    final errors = <ParticipantError>[];
    p.errors.listen(errors.add);
    final gone = connection!.state.firstWhere(
      (s) => s is RpcClientDisconnected,
    );
    session!.dispose();
    await host!.close();
    await gone;
    await settle();
    expect(errors.map((e) => (e.op['op'], e.code)), [
      ('join', ParticipantErrorCode.lost),
    ]);
  });

  test('away, it keeps the last facts it said, as many as it may, and tells '
      'how many went', () async {
    final sessions = <RemoteSession>[];
    final hosts = <RpcPeerEndpoint>[];
    final connection = RpcClientConnection(
      transportFactory: (_) async {
        final (c, s) = RpcChannelTransport.memoryPair();
        final h = RpcPeerEndpoint(transport: s);
        final session = r
            .participant(kittens, vocabularies: [WordSet.open('kittens')])
            .serve(h);
        h.start();
        sessions.add(session);
        hosts.add(h);
        return c;
      },
      backoff: const RpcFixedBackoff(Duration(milliseconds: 10)),
    );
    final p = await RemoteParticipant.join(connection, keepAway: 2);
    final errors = <ParticipantError>[];
    p.errors.listen(errors.add);
    final lamps = Lamps();
    p.attach([lamps]);
    await p.flush();

    final offline = connection.state.firstWhere((s) => s is! RpcClientOnline);
    sessions.last.dispose();
    await hosts.last.close();
    await offline;
    lamps
      ..purr()
      ..lit = true
      ..purr()
      ..purr();

    final back = DateTime.now().add(const Duration(seconds: 5));
    while (r.recent('plugin/kittens/kittens.purred').length < 2 &&
        DateTime.now().isBefore(back)) {
      await settle();
    }
    expect(r.recent('plugin/kittens/kittens.purred').map((f) => f.payload), [
      {'on': true},
      {'on': true},
    ], reason: 'the last two');
    expect(errors.single.code, ParticipantErrorCode.dropped);
    expect(errors.single.why, contains('1 facts'));

    await p.dispose();
    await connection.dispose();
    for (final s in sessions) {
      s.dispose();
    }
    for (final h in hosts) {
      await h.close();
    }
  });

  test('it outlives a lost connection: the new session gets its words as '
      'they stand, and then what it said while away', () async {
    final sessions = <RemoteSession>[];
    final hosts = <RpcPeerEndpoint>[];
    final connection = RpcClientConnection(
      transportFactory: (_) async {
        final (c, s) = RpcChannelTransport.memoryPair();
        final h = RpcPeerEndpoint(transport: s);
        final session = r
            .participant(kittens, vocabularies: [WordSet.open('kittens')])
            .serve(h);
        h.start();
        sessions.add(session);
        hosts.add(h);
        return c;
      },
      backoff: const RpcFixedBackoff(Duration(milliseconds: 10)),
    );
    final p = await RemoteParticipant.join(connection);
    final lamps = Lamps();
    p.attach([lamps]);
    await p.flush();
    expect(r.read('plugin/kittens/kittens.lamp'), false);

    // The connection drops: the host ends the session, its words go.
    final offline = connection.state.firstWhere((s) => s is! RpcClientOnline);
    sessions.last.dispose();
    await hosts.last.close();
    await offline;
    expect(r.commandDescriptor('plugin/kittens/kittens.turn'), isNull);

    // Away, it writes and says.
    lamps.lit = true;
    p.sync();
    lamps.purr();

    final back = DateTime.now().add(const Duration(seconds: 5));
    while (r.read('plugin/kittens/kittens.lamp') != true &&
        DateTime.now().isBefore(back)) {
      await settle();
    }
    expect(sessions, hasLength(2));
    expect(
      r.read('plugin/kittens/kittens.lamp'),
      true,
      reason: 'its value as it stands',
    );
    expect(r.recent('plugin/kittens/kittens.purred').map((f) => f.payload), [
      {'on': true},
    ], reason: 'what it said away');
    final served = await r.call('plugin/kittens/kittens.turn', {
      'on': false,
    }, by: crew);
    expect(served.ok, isTrue, reason: '$served');
    expect(lamps.lit, isFalse, reason: 'served over the new connection');

    await p.dispose();
    await connection.dispose();
    for (final s in sessions) {
      s.dispose();
    }
    for (final h in hosts) {
      await h.close();
    }
  });

  test('a call whose owner across a connection goes before it answers '
      'ends lost, not failed: it may have run, what it wrote stands', () async {
    final p = await join();
    final mark = p.defineState(
      StateDescriptor('plugin/kittens/kittens.mark', type: const BoolType()),
    );
    final never = Completer<void>();
    p.defineCommand(
      CommandDescriptor('plugin/kittens/kittens.slow', callers: Callers.anyone),
      (call) async {
        mark.set(true);
        await never.future;
      },
    );
    await p.flush();
    final r1 = r
        .participant(crew)
        .call('plugin/kittens/kittens.slow', const {}, id: 's1');
    await settle();
    expect(r.read('plugin/kittens/kittens.mark'), isTrue, reason: 'it ran');
    await host!.close();
    expect(await r1, isA<CallLost>());
  });

  test('a guest\'s attach the host refuses is all or none, as in the '
      'host\'s process: its owners are withdrawn, and it throws', () async {
    final (c, srv) = RpcChannelTransport.memoryPair();
    final h = host = RpcPeerEndpoint(transport: srv);
    session = r
        .participant(kittens, vocabularies: [WordSet.open('kittens')])
        .serve(h, limits: const SessionLimits(words: 1));
    h.start();
    connection = RpcClientConnection(
      transportFactory: (_) async => c,
      shouldReconnect: (_) => false,
    );
    final p = await RemoteParticipant.join(connection!);
    final lamps = Lamps()
      ..onDispose(() => throw ArgumentError('secondary cleanup failure'));
    final told = <ParticipantError>[];
    p.errors.listen(told.add);
    await expectLater(p.attach([lamps]), throwsStateError);
    await settle();
    expect(
      r.stateDescriptor('plugin/kittens/kittens.lamp'),
      isNull,
      reason: 'withdrawn',
    );
    told.clear();

    // What it writes withdrawn goes nowhere, as in the host's process.
    lamps.turn(on: true);
    await p.flush();
    expect(told, isEmpty);
    // It says it was withdrawn, and is not attached again.
    expect(() => OwnerParticipant(lamps).participant, throwsStateError);
    await expectLater(p.attach([lamps]), throwsStateError);
    await p.dispose();
  });
}

enum _Focus<T> implements IStateWord<T> {
  room<String>('house.focus');

  const _Focus(this.name);
  @override
  final String name;
  @override
  Shape<T> get shape => const PlainShape(TextType()) as Shape<T>;
  @override
  String? get key => null;
}
