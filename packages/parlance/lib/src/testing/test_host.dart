// Internal to the library: what these files show is not a promise
// Documented surface lives in schema.dart and app.dart.
// ignore_for_file: public_member_api_docs
import 'dart:async';

import 'package:clock/clock.dart';
import 'package:rpc_dart/rpc_dart.dart';

import '../host.dart';
import '../participant/local.dart';
import '../participant/owner.dart' show IOwner, OwnerGroup;
import '../participant/participant.dart';
import '../registry/address.dart';
import '../registry/cause.dart';
import '../registry/descriptors.dart';
import '../registry/messages.dart';
import '../registry/registry.dart';
import '../registry/words.dart';
import '../remote/participant.dart';
import '../remote/session.dart';

/// A registry for a test, what happened in it, and stand-ins for the
/// modules the test leaves out (SPEC §24).
///
/// The module under test gets a participant of its own ([participant], or
/// [join] for one across a connection); the words of others it needs are
/// stood in for by [standInState], [standInKeyed], [standInCommand],
/// [standInFact]; what it did is read
/// back by [written], [said] and [calls] after [settle].
final class TestHost {
  factory TestHost({Clock? clock, LogScope? log}) {
    final errors = <Object>[];
    return TestHost._(
      Host(clock: clock, log: log, onError: (e, _) => errors.add(e)),
      errors,
    );
  }

  TestHost._(this._host, this.errors) {
    _tickSubscription = registry.ticks.listen(ticks.add);
    _callSubscription = registry.calls.listen(calls.add);
  }

  /// The host the test runs, as `main` would make it.
  final Host _host;

  /// Every tick committed, in order, once [settle] has let them come.
  final List<Tick> ticks = [];

  /// Every finished call, in order, once [settle] has let them come.
  final List<CallRecord> calls = [];

  /// What went to the registry's error sink: a guard that threw, a
  /// listener that failed. A test that expects none says
  /// `expect(host.errors, isEmpty)`.
  final List<Object> errors;

  late final StreamSubscription<Tick> _tickSubscription;
  late final StreamSubscription<CallRecord> _callSubscription;

  final Map<(Principal, String), LocalParticipant> _standIns = {};
  final List<IParticipant> _modules = [];
  final List<IRemoteSession> _sessions = [];

  final List<RpcPeerEndpoint> _hosts = [];
  final List<IRemoteParticipant> _remotes = [];
  final List<RpcClientConnection> _connections = [];

  /// Its registry, for what the test reads back.
  Registry get registry => _host.registry;

  /// Applies the host's override to one publication without recreating it.
  void setAccess({required WordAddress address, required WordAccess access}) =>
      _host.setAccess(address: address, access: access);

  /// Restores the publication's declared access policy.
  void clearAccess({required WordAddress address}) =>
      _host.clearAccess(address: address);

  void setParticipantAccess(
    Principal who, {
    required Map<WordAddress, WordRole> allowed,
  }) => _host.setParticipantAccess(who, allowed: allowed);

  void clearParticipantAccess(Principal who) =>
      _host.clearParticipantAccess(who);

  /// A participant for the module under test, its [owners] attached, as
  /// `main` would make it.
  IParticipant participant(
    Principal who, {
    Iterable<IOwner> owners = const [],
    Iterable<WordSet> vocabularies = const [],
    ParticipantRights rights = ParticipantRights.none,
    WordAccess access = WordAccess.none,
  }) {
    final p = _host.participant(
      who,
      owners: owners,
      vocabularies: vocabularies,
      rights: rights,
      access: access,
    );
    _modules.add(p);
    return p;
  }

  /// The module under test across a connection, in memory: the host
  /// serves it ([Host.serve]), and it joins. The connection carries frames as bytes, encoded and decoded as
  /// across a process boundary, so what passes here passes over a real
  /// wire: a value that is no JSON fails here as it would there.
  Future<IRemoteParticipant> join(
    Principal who, {
    Iterable<WordSet> vocabularies = const [],
    ParticipantRights rights = ParticipantRights.none,
    WordAccess access = WordAccess.none,
  }) async {
    final (client, server) = RpcChannelTransport.pair();
    final host = RpcPeerEndpoint(transport: server);
    final session = _host.serve(
      who,
      host,
      vocabularies: vocabularies,
      rights: rights,
      access: access,
    );
    host.start();
    _sessions.add(session);
    _hosts.add(host);
    final connection = RpcClientConnection(
      transportFactory: (_) async => client,
      shouldReconnect: (_) => false,
    );
    _connections.add(connection);
    // Its owners read the time by the host's clock, a test's when given.
    final p = await RemoteParticipant.join(connection, clock: registry.clock);
    _remotes.add(p);
    return p;
  }

  /// The participant standing in for the owner of [name]: the owner of
  /// its vocabulary (`water` of `water.level`), another module's than the
  /// one under test.
  LocalParticipant _standInFor(Principal target, String name) {
    final vocabulary = name.split('.').first;
    return _standIns[(target, vocabulary)] ??= registry.participant(
      target,
      vocabularies: [WordSet.open(vocabulary)],
    );
  }

  /// A stand-in owner of another module's state [word], one with no key,
  /// holding [value]: a [Single], as an owner keeps its own, set and
  /// removed again by the test.
  Single<T> standInState<T>(
    IStateWord<T> word,
    T value, {
    required Principal target,
  }) {
    if (word.key != null) {
      throw ArgumentError('${word.name} is keyed: standInKeyed it');
    }
    final s = Single<T>()..set(value);
    Single.attach(
      s,
      GeneratedWords.own(_standInFor(target, word.name)).state(word).define(),
    );
    Single.write(s);
    return s;
  }

  /// A stand-in owner of another module's keyed state [word], holding
  /// [values] by key: a [Keyed], as an owner keeps its own, set and
  /// removed again by the test.
  Keyed<T> standInKeyed<T>(
    IStateWord<T> word,
    Map<String, T> values, {
    required Principal target,
  }) {
    if (word.key == null) {
      throw ArgumentError('${word.name} has no key: standInState it');
    }
    final k = Keyed<T>();
    for (final MapEntry(:key, :value) in values.entries) {
      k.set(key, value);
    }
    Keyed.attach(
      k,
      GeneratedWords.own(_standInFor(target, word.name)).state(word).define(),
    );
    Keyed.writeAll(k);
    return k;
  }

  /// A stand-in serving another module's command [word]: every call's
  /// params are kept in [CommandStandIn.params]; it answers what [answer]
  /// gives, or nothing, when [word] may answer nothing ([ArgumentError]
  /// otherwise). Anyone may call it, unless [callers] say otherwise.
  CommandStandIn<P, R> standInCommand<P, R>(
    ICommandWord<P, R> word, {
    required Principal target,
    FutureOr<R> Function(P params)? answer,
    Callers callers = Callers.anyone,
  }) {
    if (answer == null && null is! R) {
      throw ArgumentError(
        '${word.name} answers $R, never nothing: give answer',
      );
    }
    final stub = CommandStandIn<P, R>._();
    GeneratedWords.own(_standInFor(target, word.name)).command(word).serve((
      params,
    ) {
      stub.params.add(params);
      if (answer != null) return answer(params);
      return null as R;
    }, callers: callers);
    return stub;
  }

  /// A stand-in speaker of another module's fact [word].
  IFactSayerOf<T> standInFact<T>(
    IFactWord<T> word, {
    required Principal target,
  }) => GeneratedWords.own(_standInFor(target, word.name)).fact(word).define();

  /// The values [word] (of [key]) was given, in order, as committed: null
  /// for a removal. Read after [settle].
  List<T?> written<T>(
    IStateWord<T> word, {
    required Principal target,
    String? key,
  }) => [
    for (final t in ticks)
      for (final c in t.changes)
        if (c.state == WordAddress(target, word.name).toString() &&
            c.key == key)
          c.removed ? null : word.shape.fromJson(c.value),
  ];

  /// The payloads of [word] said, in order. Read after [settle].
  List<T> said<T>(IFactWord<T> word, {required Principal target}) => [
    for (final t in ticks)
      for (final f in t.facts)
        if (f.fact == WordAddress(target, word.name).toString())
          word.shape.fromJson(f.payload),
  ];

  /// The finished calls of [word], a command or a query, in order. Read
  /// after [settle].
  List<CallRecord> callsOf(IWord word, {required Principal target}) => [
    for (final c in calls)
      if (c.command == WordAddress(target, word.name).toString()) c,
  ];

  /// Lets what is under way come: participants across a connection
  /// answered, owners done, ticks and call records delivered, until 20
  /// turns of the event loop in a row bring nothing new. What waits on
  /// time (a timer, a clock) is not waited for.
  Future<void> settle() async {
    for (final p in _remotes) {
      await p.settle();
    }
    var quiet = 0;
    for (var i = 0; i < 1000 && quiet < 20; i++) {
      final before = ticks.length + calls.length;
      await OwnerGroup.idle();
      quiet = ticks.length + calls.length == before ? quiet + 1 : 0;
    }
  }

  /// Ends it all: the participants across a connection, their sessions,
  /// the modules' participants, the last made first, then the stand-ins,
  /// so a module never sees what it reads go before it does, and the
  /// registry.
  Future<void> dispose() async {
    for (final p in _remotes) {
      await p.dispose();
    }
    for (final c in _connections) {
      await c.dispose();
    }
    for (final s in _sessions) {
      s.dispose();
    }
    for (final h in _hosts) {
      await h.close();
    }
    for (final p in _modules.reversed) {
      p.dispose();
    }
    for (final p in _standIns.values) {
      p.dispose();
    }
    await _tickSubscription.cancel();
    await _callSubscription.cancel();
    await _host.dispose();
  }
}

/// A stand-in for another module's command ([TestHost.standInCommand]).
final class CommandStandIn<P, R> {
  CommandStandIn._();

  /// The params of every call it served, in order.
  final List<P> params = [];
}
