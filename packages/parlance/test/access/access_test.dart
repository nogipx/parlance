import 'dart:async';

import 'package:parlance/app.dart';
import 'package:parlance/testing.dart';
import 'package:parlance/tools.dart';
import 'package:parlance/src/registry/registry.dart' show RawRegistry;
import 'package:rpc_dart/rpc_dart.dart';
import 'package:parlance/src/remote/contract.dart'
    show WireFeedRequest, WireFeedItem;
import 'package:test/test.dart';

import '../addressing/target_test.dart' as f;

const denied = Callers({});
const warning = Callers({'*': Access.warn});
WordAddress at(String word) => WordAddress(f.work, 'counter.$word');
Matcher refused = isA<CallRefused>().having(
  (r) => r.code,
  'code',
  Refusal.notPermitted,
);
Matcher revoked = isA<StreamFailure>().having(
  (e) => e.code,
  'code',
  StreamFailureCode.notPermitted,
);

void main() {
  for (final ownerRemote in [false, true]) {
    for (final readerRemote in [false, true]) {
      group('owner=$ownerRemote reader=$readerRemote', () {
        late TestHost host;
        late IParticipant reader;
        late f.ICounterClient client;
        late f.Counting counter;
        setUp(() async {
          host = TestHost();
          counter = f.Counting(2);
          if (ownerRemote) {
            final p = await host.join(
              f.work,
              vocabularies: [f.CounterVocabulary.definition],
              access: const WordAccess(callers: Callers.anyone),
            );
            await p.attach([counter]);
          } else {
            host.participant(
              f.work,
              owners: [counter],
              access: const WordAccess(callers: Callers.anyone),
            );
          }
          reader = readerRemote
              ? await host.join(f.ann)
              : host.participant(f.ann);
          client = f.ICounterClient(participant: reader, target: f.work);
          await host.settle();
        });
        tearDown(() async {
          await host.dispose();
        });

        test(
          'participant may use only the granted address and interaction',
          () async {
            final allowed = {
              at('add'): WordRole.command,
              at('current'): WordRole.command,
            };
            host.setParticipantAccess(f.ann, allowed: allowed);
            allowed.clear();
            await host.settle();
            final facts = <int>[];
            final sub = client.changed.payloads.listen(
              (e) => facts.add(e.value),
            );
            addTearDown(sub.cancel);
            expect(await client.add(amount: 2), 4);
            expect(client.value.value, isNull);
            expect(await reader.raw.fetch(at('value').toString()), isEmpty);
            expect(await client.changed.recent(5), isEmpty);
            expect(facts, isEmpty);
            expect(
              await reader.raw.call(at('current').toString(), {}),
              refused,
            );
            expect(
              await reader.raw
                  .ofOwner('panel')
                  .call(at('current').toString(), {}),
              refused,
            );
            await expectLater(client.samples().toList(), throwsA(revoked));
            await expectLater(client.sum(Stream.value(1)), throwsA(revoked));
            await expectLater(
              client.scale(Stream.value(1)).toList(),
              throwsA(revoked),
            );
            final words = (await reader.targets(
              vocabulary: 'counter',
            )).single.vocabularies.single.words;
            for (final w in words) {
              expect(
                w.status,
                w.address == at('add')
                    ? const WordReady()
                    : const WordNotPermitted(),
              );
            }
            host.setAccess(
              address: at('add'),
              access: const WordAccess(callers: denied),
            );
            expect(
              await reader.raw.call(at('add').toString(), {'amount': 3}),
              refused,
            );
            expect(counter.value.value, 4);
            host.clearAccess(address: at('add'));
            host.setParticipantAccess(f.ann, allowed: {});
            expect(
              await reader.raw.ofOwner('panel').call(at('add').toString(), {
                'amount': 3,
              }),
              refused,
            );
            host.clearParticipantAccess(f.ann);
            await host.settle();
            expect(await client.current(), 4);
            expect(client.value.value, 4);
          },
        );

        test(
          'revocation drops queued values only for the restricted reader',
          () async {
            final other = f.ICounterClient(
              participant: host.participant(f.personal),
              target: f.work,
            );
            final mine = <int?>[], theirs = <int?>[], facts = <int>[];
            final a = client.value.changes.listen(mine.add);
            final b = other.changed.payloads.listen((e) => theirs.add(e.value));
            final c = client.changed.payloads.listen((e) => facts.add(e.value));
            await host.settle();
            a.pause();
            b.pause();
            c.pause();
            counter.value.set(70);
            counter.announce('pending', 70);
            await host.settle();
            host.setParticipantAccess(f.ann, allowed: {});
            counter.value.set(80);
            await host.settle();
            host.setParticipantAccess(
              f.ann,
              allowed: {
                at('value'): WordRole.state,
                at('changed'): WordRole.fact,
              },
            );
            await host.settle();
            a.resume();
            b.resume();
            c.resume();
            await host.settle();
            expect(mine, isNot(contains(70)));
            expect(mine.last, 80);
            expect(theirs, contains(70));
            expect(facts, isEmpty);
            await a.cancel();
            await b.cancel();
            await c.cancel();
          },
        );

        test(
          'host overrides and clearing affect calls, catalogs and discovery',
          () async {
            host.setAccess(
              address: at('add'),
              access: const WordAccess(callers: denied),
            );
            await host.settle();
            expect(
              client.status(f.CounterCommand.add),
              const WordNotPermitted(),
            );
            expect(
              await reader.raw.call(at('add').toString(), {'amount': 4}),
              refused,
            );
            expect(
              (await reader.targets(
                word: f.CounterCommand.add.name,
              )).single.vocabularies.single.words.single.status,
              const WordNotPermitted(),
            );
            expect(client.mismatches, isEmpty);
            host.clearAccess(address: at('add'));
            await host.settle();
            expect(await client.add(amount: 4), 6);
            expect(client.status(f.CounterCommand.add), const WordReady());
          },
        );

        test(
          'state and fact listeners revoke, clear cached values and resume',
          () async {
            final values = <int?>[], facts = <int>[];
            final s = client.value.changes.listen(values.add);
            final t = client.changed.payloads.listen((e) => facts.add(e.value));
            await host.settle();
            expect(client.value.value, 2);
            host.setAccess(
              address: at('value'),
              access: const WordAccess(readers: denied),
            );
            host.setAccess(
              address: at('changed'),
              access: const WordAccess(readers: denied),
            );
            await host.settle();
            counter.value.set(20);
            counter.announce('hidden', 20);
            await host.settle();
            expect(client.value.value, isNull);
            expect(values.last, isNull);
            expect(facts, isEmpty);
            host.clearAccess(address: at('value'));
            host.clearAccess(address: at('changed'));
            await host.settle();
            expect(client.value.value, 20);
            expect(values.last, 20);
            expect(facts, isEmpty, reason: 'revoked facts are not replayed');
            counter.announce('visible', 21);
            await host.settle();
            expect(facts, [21]);
            await s.cancel();
            await t.cancel();
          },
        );

        test(
          'paused consumers do not replay revoked values or facts after regrant',
          () async {
            final values = <int?>[], facts = <int>[];
            final states = client.value.changes.listen(values.add);
            final events = client.changed.payloads.listen(
              (e) => facts.add(e.value),
            );
            await host.settle();
            states.pause();
            events.pause();
            counter.value.set(77);
            counter.announce('queued', 77);
            await host.settle();
            host.setAccess(
              address: at('value'),
              access: const WordAccess(readers: denied),
            );
            host.setAccess(
              address: at('changed'),
              access: const WordAccess(readers: denied),
            );
            await host.settle();
            counter.value.set(99);
            counter.announce('revoked', 99);
            await host.settle();
            host.clearAccess(address: at('value'));
            host.clearAccess(address: at('changed'));
            await host.settle();
            states.resume();
            events.resume();
            await host.settle();
            expect(values, isNot(contains(77)));
            expect(values.last, 99);
            expect(facts, isEmpty);
            counter.announce('new', 100);
            await host.settle();
            expect(facts, [100]);
            await states.cancel();
            await events.cancel();
          },
        );

        test(
          'rapid revoke and regrant discard already queued snapshots and facts',
          () async {
            final values = <int?>[], facts = <int>[];
            final s = client.value.changes.listen(values.add);
            final t = client.changed.payloads.listen((e) => facts.add(e.value));
            await host.settle();
            s.pause();
            t.pause();
            counter.value.set(77);
            counter.announce('old', 77);
            await host.settle();
            counter.value.set(99);
            counter.announce('also-old', 99);
            await host.settle();
            host.setAccess(
              address: at('value'),
              access: const WordAccess(readers: denied),
            );
            host.setAccess(
              address: at('changed'),
              access: const WordAccess(readers: denied),
            );
            host.clearAccess(address: at('value'));
            host.clearAccess(address: at('changed'));
            await host.settle();
            s.resume();
            t.resume();
            await host.settle();
            // A remote mirror may notify its cleared cache before the fresh snapshot.
            expect(values.first, 2);
            expect(values, isNot(contains(77)));
            expect(values.last, 99);
            expect(facts, isEmpty);
            await s.cancel();
            await t.cancel();
          },
        );

        test(
          'state and fact warnings describe admission rather than each update',
          () async {
            host.setAccess(
              address: at('value'),
              access: const WordAccess(readers: warning),
            );
            host.setAccess(
              address: at('item'),
              access: const WordAccess(readers: warning),
            );
            host.setAccess(
              address: at('changed'),
              access: const WordAccess(readers: warning),
            );
            await host.settle();
            final seen = <AccessWarning>[];
            final observer = host.registry.accessWarnings.listen(seen.add);
            final s = client.value.changes.listen((_) {});
            final k = client.item.changes.listen((_) {});
            final t = client.changed.payloads.listen((_) {});
            await host.settle();
            expect(seen, isNotEmpty);
            seen.clear();
            counter.value.set(5);
            counter.item.set('same-id', 5);
            counter.announce('fresh', 5);
            await host.settle();
            expect(
              seen,
              isEmpty,
              reason: 'updates are not additional admissions',
            );
            await client.changed.recent(10);
            await host.settle();
            expect(seen.single.operation, AccessOperation.read);
            await s.cancel();
            await k.cancel();
            await t.cancel();
            await observer.cancel();
          },
        );

        test(
          'retry checks current ACL without losing completed identity',
          () async {
            final raw = reader.raw;
            expect(
              (await raw.call(at('add').toString(), {
                'amount': 1,
              }, id: 'retry')).ok,
              isTrue,
            );
            host.setAccess(
              address: at('add'),
              access: const WordAccess(callers: denied),
            );
            await host.settle();
            expect(
              await raw.call(at('add').toString(), {'amount': 1}, id: 'retry'),
              refused,
            );
            host.clearAccess(address: at('add'));
            await host.settle();
            expect(
              (await raw.call(at('add').toString(), {
                'amount': 1,
              }, id: 'retry')).ok,
              isTrue,
            );
            expect(await client.current(), 3);
          },
        );

        test(
          'warn observes real interactions while inspection stays silent',
          () async {
            final seen = <AccessWarning>[];
            final sub = host.registry.accessWarnings.listen(seen.add);
            host.setAccess(
              address: at('add'),
              access: const WordAccess(callers: warning),
            );
            host.setAccess(
              address: at('current'),
              access: const WordAccess(callers: warning),
            );
            host.setAccess(
              address: at('samples'),
              access: const WordAccess(readers: warning),
            );
            await host.settle();
            client.status(f.CounterCommand.add);
            await reader.targets(vocabulary: f.CounterVocabulary.name);
            await reader.raw.describe();
            await host.settle();
            expect(seen, isEmpty);
            await client.add(amount: 3);
            await client.current();
            expect(await client.samples().toList(), [2, 3]);
            await host.settle();
            expect(seen.map((e) => e.operation), [
              AccessOperation.call,
              AccessOperation.query,
              AccessOperation.openStream,
            ]);
            expect(
              seen.every(
                (e) => e.by == f.ann && e.word.startsWith('module/work/'),
              ),
              isTrue,
            );
            expect(seen.every((e) => e.id != null), isTrue);
            await sub.cancel();
          },
        );
      });
    }
  }

  test(
    'pre-publication overrides are immutable, isolate targets, survive republishing',
    () async {
      final host = Host();
      addTearDown(host.dispose);
      final rules = {'*': Access.deny};
      host.setAccess(
        address: at('value'),
        access: WordAccess(readers: Callers(rules)),
      );
      rules['*'] = Access.allow;
      var owner = host.participant(
        f.work,
        owners: [f.Counting(2)],
        access: const WordAccess(callers: Callers.anyone),
      );
      host.participant(
        f.personal,
        owners: [f.Counting(8)],
        access: const WordAccess(callers: Callers.anyone),
      );
      final user = host.participant(f.ann);
      final a = f.ICounterClient(participant: user, target: f.work);
      final b = f.ICounterClient(participant: user, target: f.personal);
      expect(a.value.value, isNull);
      expect(b.value.value, 8);
      owner.dispose();
      owner = host.participant(
        f.work,
        owners: [f.Counting(5)],
        access: const WordAccess(callers: Callers.anyone),
      );
      expect(a.value.value, isNull);
      host.clearAccess(address: at('value'));
      expect(a.value.value, 5);
      expect(
        () => host.setAccess(
          address: at('value'),
          access: const WordAccess(callers: denied),
        ),
        throwsArgumentError,
      );
      expect(
        a.value.value,
        5,
        reason: 'invalid policy leaves current access intact',
      );
      owner.dispose();
    },
  );

  test(
    'a policy precedes joins and publications and targets exact instances',
    () async {
      final host = TestHost();
      addTearDown(host.dispose);
      host.setParticipantAccess(f.bare, allowed: {at('value'): WordRole.state});
      final reader = await host.join(
        f.bare,
        vocabularies: [f.CounterVocabulary.definition],
        access: const WordAccess(callers: Callers.anyone),
      );
      await reader.attach([f.Counting(5)]);
      for (final target in [f.work, f.personal]) {
        host.participant(
          target,
          owners: [f.Counting(3)],
          access: const WordAccess(callers: Callers.anyone),
        );
      }
      await host.settle();
      final own = f.ICounterClient(participant: reader, target: f.bare);
      final granted = f.ICounterClient(participant: reader, target: f.work);
      final other = f.ICounterClient(participant: reader, target: f.personal);
      expect(await own.add(amount: 2), 7);
      expect((await reader.raw.fetch(at('value').toString())).values, [3]);
      expect(granted.status(f.CounterCommand.add), const WordNotPermitted());
      expect(other.status(f.CounterState.value), const WordNotPermitted());
      await reader.dispose();
      final rejoined = await host.join(f.bare);
      expect(
        await rejoined.raw.fetch(
          WordAddress(f.personal, 'counter.value').toString(),
        ),
        isEmpty,
      );
      expect((await rejoined.raw.fetch(at('value').toString())).values, [3]);
    },
  );

  test('changing a guest policy closes its active stream', () async {
    final host = TestHost();
    addTearDown(host.dispose);
    final source = StreamController<int>();
    addTearDown(source.close);
    final owner = host.participant(
      f.work,
      vocabularies: [f.CounterVocabulary.definition],
    );
    GeneratedWords.own(
      owner,
    ).serverStream(f.CounterServerStream.samples).serve((_) => source.stream);
    host.setParticipantAccess(
      f.ann,
      allowed: {at('samples'): WordRole.serverStream},
    );
    final reader = await host.join(f.ann);
    final client = f.ICounterClient(participant: reader, target: f.work);
    final result = expectLater(
      client.samples(),
      emitsInOrder([1, emitsError(revoked), emitsDone]),
    );
    await host.settle();
    source.add(1);
    await host.settle();
    host.setParticipantAccess(f.ann, allowed: {});
    await result;
    expect(host.registry.activeStreams, isEmpty);
  });

  test(
    'host can widen an explicit declaration and clearing restores it',
    () async {
      final host = Host();
      addTearDown(host.dispose);
      final p = host.participant(
        f.work,
        vocabularies: [const WordSet.open('counter')],
        access: const WordAccess(readers: Callers.anyone),
      );
      p.raw
          .defineState(
            StateDescriptor(
              'counter.value',
              type: const IntType(),
              readers: denied,
            ),
          )
          .set(4);
      final user = host.participant(f.ann);
      final client = f.ICounterClient(participant: user, target: f.work);
      expect(client.value.value, isNull);
      host.setAccess(
        address: at('value'),
        access: const WordAccess(readers: Callers.anyone),
      );
      expect(client.value.value, 4);
      host.clearAccess(address: at('value'));
      expect(client.value.value, isNull);
    },
  );

  test(
    'an asked guard cannot start a handler after revocation; an already started call finishes',
    () async {
      final host = Host();
      addTearDown(host.dispose);
      final p =
          host
                  .participant(
                    f.work,
                    vocabularies: [const WordSet.open('counter')],
                  )
                  .raw
              as LocalParticipant;
      final gate = Completer<void>(), judging = Completer<void>();
      final guard = p.addAskedGuard('wait', (_) async {
        judging.complete();
        await gate.future;
        return null;
      });
      var ran = 0;
      p.defineCommand(
        CommandDescriptor(
          'counter.add',
          params: const RecordType({}),
          callers: Callers.anyone,
        ),
        (_) {
          ran++;
        },
      );
      final user = host.participant(f.ann).raw;
      final first = user.call(at('add').toString(), {});
      await judging.future;
      host.setAccess(
        address: at('add'),
        access: const WordAccess(callers: denied),
      );
      gate.complete();
      expect(await first, refused);
      expect(ran, 0);
      guard.dispose();
      host.clearAccess(address: at('add'));
    },
  );

  for (final ownerRemote in [false, true]) {
    for (final remote in [false, true]) {
      test(
        'active server/client/bidi streams close when access is revoked (owner=$ownerRemote reader=$remote)',
        () async {
          final host = TestHost();
          addTearDown(host.dispose);
          final p = ownerRemote
              ? await host.join(
                  f.work,
                  vocabularies: [f.CounterVocabulary.definition],
                  access: const WordAccess(callers: Callers.anyone),
                )
              : host.participant(
                  f.work,
                  vocabularies: [f.CounterVocabulary.definition],
                  access: const WordAccess(callers: Callers.anyone),
                );
          final words = GeneratedWords.own(p);
          final output = StreamController<int>();
          addTearDown(output.close);
          words
              .serverStream(f.CounterServerStream.samples)
              .serve((_) => output.stream);
          words
              .clientStream(f.CounterClientStream.sum)
              .serve((_, input) => input.fold(0, (a, b) => a + b));
          words
              .bidiStream(f.CounterBidiStream.scale)
              .serve((_, input) => input);
          await host.settle();
          final reader = remote
              ? await host.join(f.ann)
              : host.participant(f.ann);
          final c = f.ICounterClient(participant: reader, target: f.work);
          final sampleErrors = <Object>[];
          final samples = c.samples().listen((_) {}, onError: sampleErrors.add);
          final incoming = StreamController<int>();
          addTearDown(incoming.close);
          final result = c.sum(incoming.stream);
          final resultCheck = expectLater(result, throwsA(revoked));
          final bidiInput = StreamController<int>();
          addTearDown(bidiInput.close);
          final bidiErrors = <Object>[];
          final bidi = c
              .scale(bidiInput.stream)
              .listen((_) {}, onError: bidiErrors.add);
          await host.settle();
          host.setAccess(
            address: at('samples'),
            access: const WordAccess(readers: denied),
          );
          host.setAccess(
            address: at('sum'),
            access: const WordAccess(callers: denied),
          );
          host.setAccess(
            address: at('scale'),
            access: const WordAccess(callers: denied),
          );
          await host.settle();
          await resultCheck;
          expect(sampleErrors.single, revoked);
          expect(bidiErrors.single, revoked);
          await samples.cancel();
          await bidi.cancel();
          expect(host.registry.activeStreams, isEmpty);
        },
      );
    }
  }
  group('consumer reconnect', () {
    late Host host;
    late f.Counting counter;
    late f.Counting other;
    late IRemoteParticipant p;
    late RpcClientConnection connection;
    late List<RpcPeerEndpoint> endpoints;
    late Completer<void> reconnect;

    setUp(() async {
      host = Host();
      addTearDown(host.dispose);
      counter = f.Counting(2);
      other = f.Counting(3);
      host.participant(
        f.work,
        owners: [counter],
        access: const WordAccess(callers: Callers.anyone),
      );
      host.participant(
        f.personal,
        owners: [other],
        access: const WordAccess(callers: Callers.anyone),
      );
      endpoints = [];
      reconnect = Completer<void>();
      connection = RpcClientConnection(
        transportFactory: (_) async {
          if (endpoints.isNotEmpty) await reconnect.future;
          final (client, server) = RpcChannelTransport.pair();
          final endpoint = RpcPeerEndpoint(transport: server);
          host.serve(f.ann, endpoint);
          endpoint.start();
          endpoints.add(endpoint);
          return client;
        },
        backoff: const RpcFixedBackoff(Duration(milliseconds: 10)),
      );
      addTearDown(() async {
        if (!reconnect.isCompleted) reconnect.complete();
        await connection.dispose();
        for (final e in endpoints) {
          await e.close();
        }
      });
      p = await Host.join(connection);
      addTearDown(p.dispose);
    });

    Future<void> disconnect() async {
      final offline = connection.state.firstWhere((s) => s is! RpcClientOnline);
      await endpoints.first.close();
      await offline;
    }

    Future<void> resume() async {
      reconnect.complete();
      for (var i = 0; i < 200 && (endpoints.length < 2 || !p.raw.synced); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await p.settle();
      expect(p.raw.synced, isTrue);
    }

    test('host policy survives and restores the current state', () async {
      final c = f.ICounterClient(participant: p, target: f.work);
      await p.settle();
      expect(c.value.value, 2);
      await disconnect();
      host.setAccess(
        address: at('value'),
        access: const WordAccess(readers: denied),
      );
      await resume();
      expect(c.status(f.CounterState.value), const WordNotPermitted());
      expect(c.value.value, isNull);
      host.clearAccess(address: at('value'));
      for (var i = 0; i < 20 && c.value.value == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(c.value.value, 2);
    });

    test(
      'a reader exception keeps its retained facts when its kind regains access',
      () async {
        final client = f.ICounterClient(participant: p, target: f.work);
        final heard = <int>[];
        final sub = client.changed.payloads.listen((e) => heard.add(e.value));
        addTearDown(sub.cancel);
        await p.settle();
        await disconnect();
        counter.announce('before', 1);
        host.setAccess(
          address: at('changed'),
          access: const WordAccess(
            readers: Callers({'user': Access.deny, 'user/ann': Access.warn}),
          ),
        );
        counter.announce('during', 2);
        host.clearAccess(address: at('changed'));
        counter.announce('after', 3);
        await resume();
        expect(heard, [1, 2, 3]);
      },
    );

    for (final participantPolicy in [false, true]) {
      test(
        'reconnect refreshes only the regranted state (participant policy: $participantPolicy)',
        () async {
          final client = f.ICounterClient(participant: p, target: f.work);
          final states = <int?>[], facts = <int>[];
          final sub = client.value.changes.listen(states.add);
          final heard = client.changed.payloads.listen(
            (e) => facts.add(e.value),
          );
          addTearDown(sub.cancel);
          addTearDown(heard.cancel);
          await p.settle();
          await disconnect();
          if (participantPolicy) {
            host.setParticipantAccess(
              f.ann,
              allowed: {at('changed'): WordRole.fact},
            );
          } else {
            host.setAccess(
              address: at('value'),
              access: const WordAccess(readers: denied),
            );
          }
          counter.value.set(70);
          counter.value.set(71);
          counter.announce('continuous', 9);
          if (participantPolicy) {
            host.clearParticipantAccess(f.ann);
          } else {
            host.clearAccess(address: at('value'));
          }
          counter.value.set(8);
          await resume();
          counter.value.set(10);
          await p.settle();
          expect(states.whereType<int>().toList(), [2, 8, 10]);
          expect(facts, [9]);
        },
      );

      test(
        'fact delivery resumes after its grant (participant policy: $participantPolicy)',
        () async {
          final client = f.ICounterClient(participant: p, target: f.work);
          final otherClient = f.ICounterClient(
            participant: p,
            target: f.personal,
          );
          final heard = <int>[], uninterrupted = <int>[];
          final sub = client.changed.payloads.listen((e) => heard.add(e.value));
          final otherSub = otherClient.changed.payloads.listen(
            (e) => uninterrupted.add(e.value),
          );
          addTearDown(sub.cancel);
          addTearDown(otherSub.cancel);
          await p.settle();
          await disconnect();
          counter.announce('pending', 1);
          final otherFact = WordAddress(f.personal, 'counter.changed');
          if (participantPolicy) {
            host.setParticipantAccess(
              f.ann,
              allowed: {otherFact: WordRole.fact},
            );
          } else {
            host.setAccess(
              address: at('changed'),
              access: const WordAccess(readers: denied),
            );
          }
          counter.announce('hidden', 2);
          other.announce('uninterrupted', 20);
          if (participantPolicy) {
            host.clearParticipantAccess(f.ann);
          } else {
            host.clearAccess(address: at('changed'));
          }
          counter.announce('retained', 3);
          await resume();
          counter.announce('live', 4);
          await p.settle();
          expect(heard, [3, 4]);
          expect(uninterrupted, [20]);
        },
      );
    }
  });
  test(
    'temporary readers and access history are released on a running host',
    () async {
      const limits = HostLimits(retainTicks: 4, retainBytes: 512);
      final host = Host(limits: limits);
      addTearDown(host.dispose);
      final counter = f.Counting(2);
      host.participant(
        f.work,
        owners: [counter],
        access: const WordAccess(callers: Callers.anyone),
      );
      final registry = host.registry;
      final cursor = registry.seq;
      for (var i = 0; i < 200; i++) {
        final guest = Principal('guest', 'id$i');
        final p = host.participant(guest);
        host.setParticipantAccess(guest, allowed: {});
        host.clearParticipantAccess(guest);
        p.dispose();
      }
      final retained = registry.accessHistoryUsage;
      expect(retained.readers, 1);
      expect(retained.changes, inInclusiveRange(1, limits.retainTicks));
      expect(retained.bytes, inInclusiveRange(1, limits.retainBytes));
      expect(registry.seq, cursor);
      expect(registry.readGrantsSince(f.ann, cursor), isNull);
      final (_, transport) = RpcChannelTransport.memoryPair();
      final endpoint = RpcPeerEndpoint(transport: transport);
      addTearDown(endpoint.close);
      final session = host.serve(f.ann, endpoint) as RemoteSession;
      Future<Snapshot> resume() async {
        final item = await session
            .onFeed(WireFeedRequest(epoch: registry.epoch, since: cursor))
            .firstWhere((i) => i.kind == 'snapshot');
        return Snapshot.fromJson(item.json);
      }

      expect((await resume()).factsLost, isFalse);
      counter.value.set(80);
      expect(registry.canResumeFeed(registry.epoch, cursor), isTrue);
      final recovery = await resume();
      expect(recovery.factsLost, isTrue);
      expect(recovery.states[at('value').toString()], {null: 80});
      session.dispose();
      for (var i = 0; i < limits.retainTicks + 2; i++) {
        counter.value.set(100 + i);
      }
      expect(registry.accessHistoryUsage, (readers: 1, changes: 0, bytes: 0));
      host.setAccess(
        address: at('value'),
        access: WordAccess(
          readers: Callers({
            for (var i = 0; i < 128; i++) 'guest/id$i': Access.allow,
          }),
        ),
      );
      host.clearAccess(address: at('value'));
      expect(registry.accessHistoryUsage, (
        readers: 1,
        changes: 0,
        bytes: 0,
      ), reason: 'one oversized reader policy must also fit the byte limit');
    },
  );
  test(
    'a resumed keyed state replaces its keys without replaying old changes',
    () async {
      final host = Host();
      addTearDown(host.dispose);
      final counter = f.Counting(1);
      host.participant(
        f.work,
        owners: [counter],
        access: const WordAccess(callers: Callers.anyone),
      );
      final registry = host.registry;
      final cursor = registry.seq;
      final item = at('item');
      host.setAccess(
        address: item,
        access: const WordAccess(readers: denied),
      );
      counter.item.set('temporary', 40);
      counter.item.remove('temporary');
      counter.item.remove('same-id');
      counter.item.set('current', 41);
      host.clearAccess(address: item);
      counter.item.set('current', 42);
      final (_, transport) = RpcChannelTransport.memoryPair();
      final endpoint = RpcPeerEndpoint(transport: transport);
      addTearDown(endpoint.close);
      final session = host.serve(f.ann, endpoint) as RemoteSession;
      final items = <WireFeedItem>[];
      final sub = session
          .onFeed(WireFeedRequest(epoch: registry.epoch, since: cursor))
          .listen(items.add);
      addTearDown(sub.cancel);
      await pumpEventQueue();
      final refreshed = items
          .singleWhere((i) => i.kind == 'values')
          .json['states'];
      expect(refreshed, {
        item.toString(): [
          {'key': 'current', 'value': 42},
        ],
      });
      expect(items.where((i) => i.kind == 'snapshot'), isEmpty);
      counter.item.set('current', 43);
      await pumpEventQueue();
      final changes = items
          .where((i) => i.kind == 'tick')
          .expand((i) => Tick.fromJson(i.json).changes)
          .where((c) => c.state == item.toString());
      expect(changes.map((c) => (c.key, c.previous, c.value)), [
        ('current', 42, 43),
      ]);
    },
  );
  test(
    'a paused host feed drops revoked payloads even after permission returns',
    () async {
      final host = Host(limits: HostLimits.light);
      addTearDown(host.dispose);
      final counter = f.Counting(2);
      host.participant(
        f.work,
        owners: [counter],
        access: const WordAccess(callers: Callers.anyone),
      );
      final (_, transport) = RpcChannelTransport.memoryPair();
      final endpoint = RpcPeerEndpoint(transport: transport);
      addTearDown(endpoint.close);
      final session = host.serve(f.ann, endpoint) as RemoteSession;
      final received = <WireFeedItem>[];
      final sub = session.onFeed(const WireFeedRequest()).listen(received.add);
      await pumpEventQueue();
      received.clear();
      sub.pause();
      counter.value.set(77);
      counter.announce('queued', 77);
      await pumpEventQueue();
      host.setAccess(
        address: at('value'),
        access: const WordAccess(readers: denied),
      );
      host.setAccess(
        address: at('changed'),
        access: const WordAccess(readers: denied),
      );
      counter.value.set(99);
      counter.announce('hidden', 99);
      host.clearAccess(address: at('value'));
      host.clearAccess(address: at('changed'));
      await pumpEventQueue();
      sub.resume();
      await pumpEventQueue();
      List<Object?> facts() => [
        for (final i in received.where((i) => i.kind == 'tick'))
          for (final f in i.json['facts'] as List? ?? const [])
            (f as Map)['payload'],
      ];
      expect(facts(), isEmpty);
      expect([
        for (final i in received.where((i) => i.kind == 'tick'))
          for (final c in i.json['changes'] as List? ?? const [])
            (c as Map)['value'],
      ], isEmpty);
      counter.announce('new', 100);
      await pumpEventQueue();
      expect(facts(), [
        {'value': 100},
      ]);
      await sub.cancel();
      session.dispose();
    },
  );

  test(
    'warn is a structured log event and identifies nested owner calls',
    () async {
      final logs = LogController();
      addTearDown(logs.dispose);
      final records = <LogEvent>[];
      final logging = logs.stream
          .where((r) => r is LogEvent)
          .cast<LogEvent>()
          .listen(records.add);
      addTearDown(logging.cancel);
      final host = Host(log: logs.scope('host'));
      addTearDown(host.dispose);
      host.participant(
        f.work,
        owners: [f.Counting(2)],
        access: const WordAccess(callers: Callers.anyone),
      );
      const bridge = Principal('module', 'proxy');
      host.participant(
        bridge,
        owners: [f.Forwarding(f.work)],
        access: const WordAccess(callers: Callers.anyone),
      );
      host.setAccess(
        address: at('add'),
        access: const WordAccess(callers: warning),
      );
      final caller = host.participant(f.ann);
      final client = f.IBridgeClient(participant: caller, target: bridge);
      final warnings = <AccessWarning>[];
      final sub = host.registry.accessWarnings.listen(warnings.add);
      addTearDown(sub.cancel);
      await client.forward(amount: 1);
      await pumpEventQueue();
      final warningEvent = warnings.single;
      expect(warningEvent.by, bridge.ofOwner('bridge'));
      expect(warningEvent.cause!.origin!.word, 'module/proxy/bridge.forward');
      expect(warningEvent.word, at('add').toString());
      final event = records.singleWhere(
        (e) => e.message == 'unexpected access',
      );
      expect(event.level, RpcLogLevel.warning);
      expect(event.data!['word'], at('add').toString());
      expect(event.data!.containsKey('params'), isFalse);
    },
  );
}
