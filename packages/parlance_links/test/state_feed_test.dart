import 'dart:async';

import 'package:parlance/app.dart';
import 'package:parlance/tools.dart';
import 'package:parlance_links/parlance_links.dart';
import 'package:rpc_dart/rpc_dart.dart';
import 'package:test/test.dart';

import 'links_test.dart' show house, plug, pump;

Future<IRawParticipant> connect(
  Host host,
  bool remote, {
  Principal who = plug,
}) async {
  if (!remote) return host.participant(who).raw;
  final (g, h) = RpcChannelTransport.memoryPair();
  final server = RpcPeerEndpoint(transport: h);
  host.serve(who, server);
  server.start();
  final endpoint = RpcPeerEndpoint(transport: g)..start();
  final guest = await Host.joinEndpoint(endpoint);
  addTearDown(() async {
    await guest.dispose();
    await endpoint.close();
    await server.close();
  });
  return guest.raw;
}

void main() {
  for (final remote in [false, true]) {
    final side = remote ? 'remote' : 'local';
    for (final (label, limits) in [
      ('normal', const HostLimits()),
      ('light', HostLimits.light),
    ]) {
      test(
        '$side $label follows one conversation over multiple state changes',
        () async {
          final host = Host(limits: limits);
          addTearDown(host.dispose);
          final s = host
              .participant(house, vocabularies: [const WordSet.open('st')])
              .raw;
          final level = s.defineState(
            StateDescriptor('st.level', type: const IntType()),
          )..set(0);
          final counts = <int>[];
          s.defineCommand(
            CommandDescriptor('st.inc', callers: Callers.anyone),
            (call) {
              counts.add(s.read('house/st.level')! as int);
              if (counts.length < 8) level.set(counts.length + 1);
            },
          );
          final p = await connect(host, remote);
          final skipped = Completer<LinkSkip>();
          final links = Links(
            p,
            conversationLimit: 2,
            onSkip: (skip) {
              if (!skipped.isCompleted) skipped.complete(skip);
            },
          );
          addTearDown(links.dispose);
          await links.load([
            {
              'id': 'increment',
              'mode': 'queue',
              'when': {'state': 'house/st.level'},
              'do': {'call': 'house/st.inc'},
            },
          ]);
          await p.settle();
          await pump();
          expect(counts, isEmpty);
          level.set(1);
          await Future.any([
            skipped.future,
            Future<void>.delayed(const Duration(seconds: 2)),
          ]);
          expect(counts, [1, 2]);
          expect(skipped.isCompleted, isTrue);
          expect((await skipped.future).reason, SkipReason.conversationLimit);
        },
      );
    }
    test(
      '$side delivers each keyed write with its own id and cause, with no history',
      () async {
        final host = Host(limits: HostLimits.light);
        addTearDown(host.dispose);
        final s = host
            .participant(house, vocabularies: [const WordSet.open('st')])
            .raw;
        final level = s.defineState(
          StateDescriptor('st.level', key: 'room', type: const IntType()),
        );
        level.set(0, key: 'a');
        final p = await connect(host, remote);
        final events = <StateEvent<int>>[];
        final done = Completer<void>();
        final sub = p
            .watchEvents(
              'house/st.level',
              const PlainShape(IntType()),
              key: 'a',
            )
            .listen((e) {
              events.add(e);
              if (e.value == 3 && !done.isCompleted) done.complete();
            });
        addTearDown(sub.cancel);
        await p.settle();
        await pump();
        expect(events.last.value, 0);
        expect(events.last.id, isNull);
        level.set(
          1,
          key: 'a',
          cause: const Cause(house, conversation: 'first'),
        );
        level.set(55, key: 'b');
        level.set(
          2,
          key: 'a',
          cause: const Cause(house, conversation: 'second'),
        );
        level.remove(key: 'a');
        level.set(3, key: 'a');
        await done.future.timeout(const Duration(seconds: 2));
        final writes = events.where((e) => e.id != null);
        expect(writes.map((e) => e.value), [1, 2, null, 3]);
        expect(writes.map((e) => e.id).toSet(), hasLength(4));
        expect(writes.take(2).map((e) => e.cause!.conversation), [
          'first',
          'second',
        ]);
      },
    );

    test(
      '$side drops events queued before revocation and establishes a new baseline',
      () async {
        final host = Host();
        addTearDown(host.dispose);
        final s = host
            .participant(house, vocabularies: [const WordSet.open('st')])
            .raw;
        final level = s.defineState(
          StateDescriptor('st.level', type: const IntType()),
        )..set(0);
        final p = await connect(host, remote);
        final values = <int?>[];
        final sub = p
            .watchEvents('house/st.level', const PlainShape(IntType()))
            .listen((e) => values.add(e.value));
        addTearDown(sub.cancel);
        await p.settle();
        await pump();
        sub.pause();
        level.set(1);
        await pump();
        host.setParticipantAccess(plug, allowed: {});
        await p.settle();
        await pump();
        level.set(2);
        host.clearParticipantAccess(plug);
        await p.settle();
        await pump();
        sub.resume();
        await pump();
        expect(values, isNot(contains(1)));
        level.set(3);
        await p.settle();
        await pump();
        expect(values.last, 3);
      },
    );
  }
}
