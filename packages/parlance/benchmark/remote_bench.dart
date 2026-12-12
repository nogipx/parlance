/// The registry across a connection (SPEC §14): a guest calls the host,
/// writes its own words, and hears the host's; the host tells many guests
/// what changed. Over a channel that encodes each message as a connection
/// does (`wire`), and over one in memory that does not (`memory`), so the
/// cost of the protocol shows apart from the cost of the encoding.
///
/// Run: `fvm dart compile exe benchmark/remote_bench.dart -o .tmp/remote && .tmp/remote`.
library;

import 'dart:async';

import 'package:parlance/tools.dart';
import 'package:parlance/src/registry/registry.dart' show RawRegistry;
import 'package:rpc_dart/rpc_dart.dart';
import 'package:parlance/src/participant/local.dart' show Participants;

const studio = Principal('studio');

String us(int micros, int n) => '${(micros / n).toStringAsFixed(1)} us';

/// [what] in a column, then [result].
String row(String what, int width, String result) =>
    '${what.padRight(width)}$result';

/// A host: a registry whose studio owns [words] states of its own, a
/// command answered at once.
final class Host {
  Host({int words = 0}) {
    final p = r.participant(
      studio,
      vocabularies: [const WordSet.open('studio')],
    );
    program = p.defineState(
      StateDescriptor('studio/studio.program', type: const IntType()),
    );
    for (var i = 0; i < words; i++) {
      p.defineState(
        StateDescriptor(
          'studio/studio.s$i',
          type: const RecordType({'v': Field(IntType())}),
          meta: const {'label': 'a state of the studio, with a label'},
        ),
      );
    }
    p.defineCommand(
      CommandDescriptor(
        'studio/studio.ping',
        params: const RecordType({'n': Field(IntType())}),
        callers: Callers.only(['widlet']),
      ),
      (c) => c.params['n'],
    );
  }

  final r = Registry();
  late final IStateHandle program;
  final List<RpcPeerEndpoint> _ends = [];

  /// A guest joined over its own channel with advertised [features].
  Future<RemoteParticipant> guest(
    String id, {
    required bool wire,
    Set<String>? features,
  }) async {
    final (g, h) = wire
        ? RpcChannelTransport.pair()
        : RpcChannelTransport.memoryPair();
    final host = RpcPeerEndpoint(transport: h);
    r
        .participant(
          Principal('widlet', id),
          vocabularies: [WordSet.open('g$id')],
        )
        .serve(host, limits: SessionLimits.unbounded, features: features);
    host.start();
    final own = RpcPeerEndpoint(transport: g)..start();
    _ends.addAll([host, own]);
    final p = await RemoteParticipant.joinEndpoint(own);
    await p.settle();
    return p;
  }

  Future<void> close() async {
    for (final e in _ends) {
      await e.close();
    }
    await r.dispose();
  }
}

/// A call the host answers at once: one waited for at a time, and many
/// sent together.
Future<void> calls(bool wire) async {
  final host = Host();
  final g = await host.guest('a', wire: wire);
  for (var i = 0; i < 200; i++) {
    final result = await g.call('studio/studio.ping', {'n': i});
    if (!result.ok) throw StateError('ping failed: ${result.why}');
  }
  const n = 2000;
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    final result = await g.call('studio/studio.ping', {'n': i});
    if (!result.ok) throw StateError('ping failed: ${result.why}');
  }
  final one = sw.elapsedMicroseconds;
  sw
    ..reset()
    ..start();
  final results = await Future.wait([
    for (var i = 0; i < n; i++) g.call('studio/studio.ping', {'n': i}),
  ]);
  final batch = sw.elapsedMicroseconds;
  if (results.any((result) => !result.ok)) {
    throw StateError('batch call failed');
  }
  print(
    'call, answered at once:    ${us(one, n)} each waited for, '
    '${us(batch, n)} each of $n sent together',
  );
  await g.dispose();
  await host.close();
}

/// The guest writes a state of its own: one write the host has before it
/// goes on, and many written as they come, the host having them all.
Future<void> writes(bool wire) async {
  final host = Host();
  final g = await host.guest('a', wire: wire);
  final seen = g.defineState(
    StateDescriptor('widlet/a/ga.seen', type: const IntType(), key: 'viewer'),
  );
  final level = g.defineState(
    StateDescriptor('widlet/a/ga.level', type: const IntType()),
  );
  await g.flush();
  for (var i = 0; i < 200; i++) {
    level.set(i);
    await g.flush();
  }
  const n = 2000;
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    level.set(i);
    await g.flush();
  }
  final one = sw.elapsedMicroseconds;
  const keys = 20000;
  sw
    ..reset()
    ..start();
  for (var i = 0; i < keys; i++) {
    seen.set(i, key: 'v${i % 5000}');
    // As a guest's code goes: a turn of the event loop now and then.
    if (i % 100 == 0) await Future<void>.delayed(Duration.zero);
  }
  await g.flush();
  final many = sw.elapsedMicroseconds;
  if (host.r.read('widlet/a/ga.seen', key: 'v4999') != keys - 1) {
    throw StateError('the host does not have the last write');
  }
  print(
    'guest writes its own:      ${us(one, n)} each flushed, '
    '${us(many, keys)} each of $keys as they come',
  );
  await g.dispose();
  await host.close();
}

/// The host writes a state [n] guests watch: how long until every one of
/// them has the value.
Future<void> fanOut(bool wire, int n) async {
  final host = Host();
  final guests = [
    for (var i = 0; i < n; i++) await host.guest('$i', wire: wire),
  ];
  var want = -1;
  var heard = 0;
  Completer<void>? all;
  final subs = [
    for (final g in guests)
      g.watch('studio/studio.program').listen((v) {
        if (v == want && ++heard == n) all?.complete();
      }),
  ];
  Future<void> once(int v) async {
    want = v;
    heard = 0;
    all = Completer();
    host.program.set(v);
    await all!.future;
  }

  for (var i = 0; i < 20; i++) {
    await once(i);
  }
  const rounds = 200;
  final sw = Stopwatch()..start();
  for (var i = 0; i < rounds; i++) {
    await once(1000 + i);
  }
  print(
    row(
      'host writes, $n watch${n == 1 ? 'es' : ''}:',
      27,
      '${us(sw.elapsedMicroseconds, rounds)} until every guest has it',
    ),
  );
  for (final s in subs) {
    await s.cancel();
  }
  for (final g in guests) {
    await g.dispose();
  }
  await host.close();
}

Future<void> main() async {
  for (final wire in [true, false]) {
    print('--- ${wire ? 'wire (encoded)' : 'memory'} ---');
    await calls(wire);
    await writes(wire);
    for (final n in [1, 10, 100]) {
      await fanOut(wire, n);
    }
  }
}
