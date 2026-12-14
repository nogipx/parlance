import 'dart:async';
import 'dart:collection';
import 'dart:developer' as developer;

import 'package:clock/clock.dart' as clock_zone;
import 'package:clock/clock.dart' show Clock;
import 'package:rpc_dart/logger.dart';

import '../core/core.dart';
import 'access.dart';
import 'address.dart';
import 'built_against.dart';
import 'cancellation.dart';
import 'cause.dart';
import 'descriptors.dart';
import 'ids.dart';
import 'journaling.dart';
import 'json.dart';
import 'messages.dart';
import 'shapes.dart';
import 'streams.dart';
import 'tracing.dart';
import 'types.dart';
import 'uses.dart';

export 'package:rpc_dart/logger.dart'
    show LogScope, LogSpanHandle, LogSpanStatus, RpcLogLevel;

export '../core/core.dart' show Disposer, IHandle;
export 'cancellation.dart' show CancellationToken;

part 'registry_access.dart';
part 'registry_calls.dart';
part 'registry_retention.dart';
part 'registry_diagnostics.dart';
part 'registry_invocation.dart';
part 'registry_raw.dart';
part 'registry_stream_observations.dart';
part 'registry_streams.dart';
part 'registry_words.dart';

typedef _AccessUpdate = ({Principal? who, Set<String> words});
typedef _AvailabilitySnapshot = ({int seq, int moved, Map<String, String> why});
typedef _ConversationOrigin = ({String conversation, Origin origin});
typedef _WatcherCursors = Map<StreamController<Object?>, int>;
typedef _WatchProjection = Object? Function(StateChange);

/// How much a host keeps of what passed (SPEC §14): what it still answers
/// a retry, a feed catching up and `recent` from. The defaults suit an
/// app; a phone may keep less.
final class HostLimits {
  /// Const constructor; the defaults suit an app.
  const HostLimits({
    this.dedupWindow = const Duration(minutes: 10),
    this.dedupLimit = 10000,
    this.dedupBytes = 8 << 20,
    this.historyBytes = 16 << 20,
    this.retainWord,
    this.retainTicks = 1000,
    this.retainBytes = 4 << 20,
    this.recentPerFact = 100,
    this.usersPerWord = 64,
    this.streams = const StreamLimits(),
    this.streamPolicy,
    this.participantBufferBytes,
  }) : assert(dedupBytes == null || dedupBytes >= 0),
       assert(historyBytes == null || historyBytes >= 0);

  /// A host that keeps nothing past what is now: no trail for `explain`,
  /// no `recent` facts, and a feed that fell behind takes a snapshot.
  /// The independent retry budget still applies.
  static const light = HostLimits(
    retainTicks: 0,
    retainBytes: 0,
    recentPerFact: 0,
  );

  /// How long ids of calls and facts are remembered to drop repeats: a
  /// retry receives the original answer while it remains cached.
  final Duration dedupWindow;

  /// How many ids of calls, and of facts, are remembered at most within
  /// [dedupWindow]: past it the oldest go, so a burst of calls (a fader
  /// dragged) does not hold ten minutes of them. A retry of one forgotten
  /// runs again.
  final int dedupLimit;

  /// Maximum estimated weight of retry parameters and results. Null disables
  /// the byte ceiling. Admission can refuse a new explicitly identified call.
  /// Evicted replies leave a marker until ID expiry to prevent duplicate work.
  final int? dedupBytes;

  /// Aggregate estimated budget for replay, access history, recent facts,
  /// call records and diagnostics. Null keeps only the per-store limits.
  /// Current state, live work and retry records are separate.
  final int? historyBytes;

  /// Pure predicate for retaining the history of a word. False makes a
  /// containing tick a replay boundary. Live delivery and retries are unchanged.
  final bool Function(String word)? retainWord;

  /// How many ticks a feed can resume from. The history of access changes
  /// has the same limit, applied separately.
  final int retainTicks;

  /// About how many bytes each history keeps: the access changes, retained ticks,
  /// the call records, the recent facts of each name. Whichever bound comes
  /// first, this or the count, drops the oldest, and the newest is kept
  /// subject to the aggregate budget and word policy; a feed behind what is kept resumes from a snapshot.
  /// Values are weighed as their JSON, roughly.
  final int retainBytes;

  /// How many of each fact are kept for `recent`.
  final int recentPerFact;

  /// How many principals the uses of one word tell apart (SPEC §6.8);
  /// past them a use is counted under the principal's kind alone
  /// (`guest`), so many guests do not grow it, and no use goes unseen.
  final int usersPerWord;

  /// Bounds on data streams, per participant and per subscription.
  final StreamLimits streams;

  /// Additional per-word ceilings. Input flows from the caller to the owner.
  /// This pure callback may only tighten host and session limits.
  final StreamLimits? Function(
    Principal caller,
    String word, {
    required bool input,
  })?
  streamPolicy;

  /// Combined pending weight across both directions of all streams opened
  /// by one participant. Null keeps independent stream budgets.
  final int? participantBufferBytes;
}

/// The registry: the vocabulary, its values, calls, guards and the feed (SPEC §§5–12).
///
/// One isolate, one writer: every commit happens here in order, so seq is a
/// total order. Participants hold handles and never each other.
final class Registry {
  /// The library's; [limits] for how much it keeps.
  Registry({
    this.limits = const HostLimits(),
    Clock? clock,
    ErrorSink? onError,
    LogScope? log,
  }) : clock = clock ?? clock_zone.clock,
       log = log ?? LogScope.noop,
       _traced = log != null && !identical(log, LogScope.noop),
       _callLog = (log ?? LogScope.noop).child('calls'),
       _tickLog = (log ?? LogScope.noop).child('ticks'),
       _accessLog = (log ?? LogScope.noop).child('access'),
       _catalogLog = (log ?? LogScope.noop).child('catalog'),
       _onError = _logged(log, onError ?? Zone.current.handleUncaughtError),
       epoch = newId() {
    _hub = LocalHub(onCommit: _committed);
  }

  /// Maximum number of word schemas tracked per principal.
  static const builtPerPrincipal = BuiltAgainst.perPrincipal;

  /// Maximum number of schema fingerprints cached across principals (SPEC §25.4).
  static const knownSchemas = BuiltAgainst.knownSchemas;

  /// Commits every state value and fact of the registry (SPEC §7, §21).
  late final LocalHub _hub;

  /// How much it keeps of what passed ([HostLimits]).
  final HostLimits limits;

  /// This registry's run; seq counts within it.
  final String epoch;

  /// Where the registry and its clients read the time; the zone's clock
  /// when the registry was made, unless given.
  final Clock clock;

  final ErrorSink _onError;

  /// Parent scope for call, tick, catalog and access logging (SPEC §9.2).
  /// Defaults to [LogScope.noop].
  final LogScope log;

  final LogScope _accessLog;
  final LogScope _callLog;
  final LogScope _tickLog;
  final LogScope _catalogLog;

  /// Whether it has a log to keep spans and traces for.
  final bool _traced;

  // Access policy
  final Map<String, WordAccess> _wordAccess = {};
  final Map<Principal, Map<String, WordRole>> _participantAccess = {};
  final Map<Principal, _ReaderRevisions> _activeReaders = {};
  final Map<String, int> _accessRevisions = {};
  int _policySerial = 0;

  final ListQueue<_PolicyChange> _policyHistory = ListQueue();
  int _policyBytes = 0;
  int _forgottenPolicySeq = -1;
  int _forgottenRevision = 0;

  final _grants = StreamController<_PolicyChange>.broadcast(sync: true);
  final _accessChanges = StreamController<_AccessUpdate>.broadcast(sync: true);
  final _accessWarnings = StreamController<AccessWarning>.broadcast();

  /// Monotonic policy revision for this canonical word, including cleared rules.
  int accessRevision(String word, {Principal? by}) {
    final publisher =
        _accessRevisions[word] ?? (_declared(word) == null ? _policySerial : 0);
    if (by == null) return publisher;
    final reader = _activeReaders[by.whole] ?? _recoverRevisions(by.whole);
    return reader.revisionOf(word, publisher);
  }

  /// Effective access changed for this canonical address; emitted synchronously.
  Stream<String> get accessChanges =>
      _accessChanges.stream.expand((change) => change.words);

  /// One policy update for this participant, including its affected addresses.
  Stream<Set<String>> accessUpdatesFor(Principal by) => _accessChanges.stream
      .where((change) => change.who == null || change.who == by.whole)
      .map((change) => change.words);

  /// Actual allowed interactions carrying a warning policy.
  Stream<AccessWarning> get accessWarnings => Stream.multi((out) {
    final sub = boundedStream<AccessWarning>(
      () => _accessWarnings.stream,
      deferStart: false,
      weigh: (event) => jsonWeight(event.toJson()),
    ).listen(out.addSync, onError: out.addErrorSync, onDone: out.closeSync);
    out.onPause = sub.pause;
    out.onResume = sub.resume;
    out.onCancel = sub.cancel;
  }, isBroadcast: true);

  static ErrorSink _logged(LogScope? log, ErrorSink sink) =>
      log == null || identical(log, LogScope.noop)
      ? sink
      : (e, s) {
          log.error('error', error: e, stackTrace: s);
          sink(e, s);
        };

  /// Sequence number of the latest commit.
  int get seq => _hub.seq;

  // --- Catalog and active streams --------------------------------------------

  final Map<String, _StateEntry> _states = {};
  final Map<String, _CommandEntry> _commands = {};
  final Map<String, _FactEntry> _facts = {};
  final Map<String, _StreamEntry> _streams = {};

  final Map<Principal, Set<_StreamObservation>> _streamReaders = {};
  final Map<String, StreamLease> _streamLeases = {};
  final Map<String, _StreamObservation> _activeStreams = {};

  final _streamEvents = StreamController<StreamEvent>.broadcast(sync: true);
  final Queue<StreamEvent> _pendingStreamEvents = Queue();
  bool _emittingStreamEvent = false;

  // Index local objects by identity, even when a name is reused.
  final Map<Object, String> _names = Map.identity();
  final Map<Object, Shape<Object?>> _shapeOf = Map.identity();

  final _catalog = StreamController<CatalogChange>.broadcast();
  final _availability = StreamController<String>.broadcast();

  // Availability can change without a tick, e.g. after a catalog update.
  int _availabilityMoved = 0;

  // All feeds share one check per tick and availability revision.
  _AvailabilitySnapshot? _unavailableNow;

  // A state withdrawn inside a batch stays alive until its removals commit.
  final Set<LocalKeyedState<String?, Object?>> _retired = Set.identity();

  void _emitStreamEvent(StreamEvent event) {
    if (_streamEvents.isClosed) return;
    _pendingStreamEvents.add(event);
    if (_emittingStreamEvent) return;
    _emittingStreamEvent = true;
    try {
      while (_pendingStreamEvents.isNotEmpty && !_streamEvents.isClosed) {
        final next = _pendingStreamEvents.removeFirst();
        final s = next.stream;
        _notice(
          s.word,
          'stream.${next.kind.name}',
          id: s.id,
          cause: s.cause,
          data: {
            'kind': s.kind,
            'termination': s.termination?.name,
            'failure': s.failure?.name,
            'why': s.failureMessage,
            'inputItems': s.input.items,
            'outputItems': s.output.items,
            'inputBytes': s.input.bytes,
            'outputBytes': s.output.bytes,
            'pendingItems': s.input.pendingItems + s.output.pendingItems,
            'inputPeakBytes': s.input.peakBytes,
            'outputPeakBytes': s.output.peakBytes,
            'peakItems': s.input.peakItems + s.output.peakItems,
          },
        );
        _streamEvents.add(next);
      }
    } finally {
      _emittingStreamEvent = false;
      _pendingStreamEvents.clear();
    }
  }

  Future<void> _closeStreamEvents() => _emittingStreamEvent
      ? Future<void>.microtask(() => _streamEvents.close())
      : _streamEvents.close();

  /// Immutable snapshots of admitted streaming operations, for host tools.
  List<StreamSnapshot> get activeStreams => List.unmodifiable([
    for (final operation in _activeStreams.values) operation.snapshot(),
  ]);

  /// Lifecycle changes, with no retained history or per-element payloads.
  Stream<StreamEvent> get streamEvents => Stream.multi((out) {
    final subscription = boundedStream<StreamEvent>(
      () => _streamEvents.stream,
      deferStart: false,
      weigh: (event) =>
          512 +
          2 *
              (event.stream.word.length +
                  event.stream.id.length +
                  event.stream.by.selector.length),
    ).listen(out.addSync, onError: out.addErrorSync, onDone: out.closeSync);
    out.onPause = subscription.pause;
    out.onResume = subscription.resume;
    out.onCancel = subscription.cancel;
  }, isBroadcast: true);

  void _announce(CatalogChange c) {
    _availabilityMoved++;
    switch (c) {
      case DescriptorAdded(:final descriptor):
        if (_policySerial > 0) {
          _accessRevisions[descriptor.name] = ++_policySerial;
        }
        _notice(descriptor.name, 'word.defined');
        if (_catalogLog.isEnabled(RpcLogLevel.info)) {
          _catalogLog.info('defined', data: {'word': descriptor.name});
        }
        _builtAgainst.wordChanged(descriptor.name);
      case DescriptorRemoved(:final descriptor):
        if (!_wordAccess.containsKey(descriptor.name)) {
          _accessRevisions.remove(descriptor.name);
        }
        for (final reader in _activeReaders.values) {
          reader.words.remove(descriptor.name);
        }
        _notice(descriptor.name, 'word.withdrawn');
        if (_catalogLog.isEnabled(RpcLogLevel.info)) {
          _catalogLog.info('removed', data: {'word': descriptor.name});
        }
        _builtAgainst.wordChanged(descriptor.name);
      case AccessChanged(:final word, :final participant):
        _notice(
          word,
          'access.changed',
          data: {
            'revision': _policySerial,
            if (participant != null) 'participant': participant.selector,
            if (participant == null)
              if (_declared(word) case final d?) 'policy': _policy(d)?.toJson(),
            'source': participant != null
                ? 'participant'
                : _wordAccess.containsKey(word)
                ? 'host'
                : 'declaration',
          },
        );
        if (_catalogLog.isEnabled(RpcLogLevel.info)) {
          _catalogLog.info('access changed', data: {'word': word});
        }
    }
    if (!_catalog.isClosed) _catalog.add(c);
  }

  /// Word additions, removals and access changes, in order.
  Stream<CatalogChange> get catalogChanges => _catalog.stream;

  /// Commands whose whyNot would answer otherwise now, though
  /// no tick says so: an owner across a connection told it, or one whose
  /// check reads what the registry does not keep.
  Stream<String> get whyNotChanges => _availability.stream;

  /// Every descriptor there is now.
  List<Descriptor> get catalog => _catalogFor(null);
  List<Descriptor> _catalogFor(Principal? by) => [
    for (final s in _states.values) _effective(s.descriptor, by: by),
    for (final c in _commands.values) _effective(c.descriptor, by: by),
    for (final f in _facts.values) _effective(f.descriptor, by: by),
    for (final s in _streams.values) _effective(s.descriptor, by: by),
  ];

  /// The descriptor of the state [name]; null for none.
  StateDescriptor? stateDescriptor(String name) =>
      _effectiveOrNull(_states[name]?.descriptor);

  /// The descriptor of the command [name]; null for none.
  CommandDescriptor? commandDescriptor(String name) =>
      switch (_commands[name]?.descriptor) {
        final CommandDescriptor d => _effective(d),
        _ => null,
      };

  /// The descriptor of the query [name]; null for none.
  QueryDescriptor? queryDescriptor(String name) =>
      switch (_commands[name]?.descriptor) {
        final QueryDescriptor d => _effective(d),
        _ => null,
      };

  /// A command's or a query's descriptor: what is called by [name].
  CallableDescriptor? callableDescriptor(String name) =>
      _effectiveOrNull(_commands[name]?.descriptor);

  /// The descriptor of the fact [name]; null for none.
  FactDescriptor? factDescriptor(String name) =>
      _effectiveOrNull(_facts[name]?.descriptor);

  /// The catalog as JSON (SPEC §14): its epoch and seq, how long a call id
  /// answers its first result, and the descriptors.
  Map<String, Object?> describe() => _describe(null);

  Map<String, Object?> _describe(Principal? by) {
    final descriptors = _catalogFor(by);
    final revisions = {..._accessRevisions};
    if (by != null) {
      final reader = _activeReaders[by.whole] ?? _recoverRevisions(by.whole);
      final words = reader.base > 0
          ? descriptors.map((d) => d.name)
          : reader.words.keys;
      for (final word in words) {
        revisions[word] = reader.revisionOf(word, revisions[word] ?? 0);
      }
    }
    return {
      'epoch': epoch,
      'seq': seq,
      'dedupWindowMs': limits.dedupWindow.inMilliseconds,
      'descriptors': [for (final d in descriptors) d.toJson()],
      if (revisions.isNotEmpty) 'accessRevisions': revisions,
    };
  }

  List<String> _unreadable(Principal by) => [
    for (final s in _states.values)
      if (!mayRead(by, s.descriptor.name)) s.descriptor.name,
    for (final f in _facts.values)
      if (!mayRead(by, f.descriptor.name)) f.descriptor.name,
    for (final s in _streams.values)
      if (!mayRead(by, s.descriptor.name)) s.descriptor.name,
  ];

  void _checkFree(String name) {
    if (_states.containsKey(name) ||
        _commands.containsKey(name) ||
        _facts.containsKey(name) ||
        _streams.containsKey(name)) {
      throw StateError('$name is defined');
    }
  }

  /// A word of a type this parlance does not know is not taken (SPEC
  /// §14): what its values may be, the registry could not check.
  void _checkKnown(Descriptor d) {
    final types = switch (d) {
      StateDescriptor(:final type) || FactDescriptor(:final type) => [type],
      CallableDescriptor(:final params, :final returns) => [params, returns],
      DataStreamDescriptor(:final params, :final type, :final input) => [
        params,
        type,
        ?input,
      ],
    };
    for (final t in types) {
      if (unknownTypeIn(t) case final u?) {
        throw ArgumentError(
          '${d.name}: ${u.json['type']} is no type this parlance knows',
        );
      }
    }
  }

  void _retire(LocalKeyedState<String?, Object?> local) {
    local.close();
    _names.remove(local);
    _shapeOf.remove(local);
  }

  void _undefine(String name) {
    if (_states[name] case final s?) {
      // The values go in one tick, as removals everyone who follows them
      // is told; what was written of them in the batch running now goes
      // with them, uncommitted.
      batch(() => s.writer.clear(tag: Cause(Principal.system)));
      _withdrawReadAccess(s.descriptor);
      _states.remove(name);
      s.writer.dispose();
      // Inside an outer batch the removals wait for it: the local state stays for
      // them to commit against, and goes after.
      if (_hub.writing) {
        _retired.add(s.local);
      } else {
        _retire(s.local);
      }
      _announce(DescriptorRemoved(s.descriptor));
    } else if (_commands.remove(name) case final c?) {
      c.serving.dispose();
      _announce(DescriptorRemoved(c.descriptor));
    } else if (_streams.remove(name) case final s?) {
      for (final stop in [...s.open]) {
        stop.end(
          const StreamFailure(
            StreamFailureCode.unavailable,
            'the stream owner was withdrawn',
          ),
        );
      }
      _announce(DescriptorRemoved(s.descriptor));
    } else if (_facts.remove(name) case final f?) {
      _withdrawReadAccess(f.descriptor);
      f.local.close();
      _names.remove(f.local);
      _shapeOf.remove(f.local);
      _announce(DescriptorRemoved(f.descriptor));
    } else {
      return;
    }
    _uses.forget(name);
  }

  // --- Ticks -----------------------------------------------------------------

  final _ticks = StreamController<Tick>.broadcast();

  /// The weight of each value held now, by its state and key: what the
  /// change that replaces it weighed when it came.
  final Map<(Object, Object?), int> _heldWeights = {};

  final ListQueue<({Tick tick, int bytes})> _retained = ListQueue();
  int _retainedBytes = 0;

  final Map<String, _RecentFacts> _recent = {};
  final _history = LinkedHashMap<Object, int>.identity();
  int _historyBytes = 0;

  /// Estimated combined weight of the bounded history stores.
  int get retainedHistoryBytes => _historyBytes;

  /// Estimated weight of retry payloads, excluding lightweight ID markers.
  int get retainedDedupBytes => _dedupBytes;

  bool _keeps(String word) => limits.retainWord?.call(word) ?? true;

  /// The facts [_recent] keeps, by id: what a message follows from is
  /// found at once, however many facts are kept.
  final Map<String, FactMessage> _recentById = {};

  // Distinguish evicted history from keys that were never written.
  final Set<({String state, String? key})> _forgottenChanges = {};

  Iterable<Tick> get _retainedTicks => _retained.map((entry) => entry.tick);
  Iterable<Tick> get _newestTicksFirst => _retainedTicks.toList().reversed;

  /// Every commit, in seq order, delivered asynchronously.
  Stream<Tick> get ticks => _ticks.stream;

  void _writeState(
    StateDescriptor d,
    String? key,
    Object? value,
    Cause cause, {
    bool asIs = false,
  }) {
    cause = _inConversation(cause);
    refuseInQuery('write ${d.name}');
    final e = _liveState(d);
    _checkKey(d, key);
    // What is the same of the value kept now passes as it is (SPEC §18).
    final was = e.local.read(key);
    final v = asIs
        ? e.shape.check(value, was: was)
        : _admit(e.shape, value, was);
    e.writer.set(key, v, tag: cause);
  }

  /// [json] as [shape] keeps it: checked as JSON first, so what is refused
  /// says so as the JSON's type says it, then made the Dart value [shape]
  /// keeps.
  Object? _admit(Shape<Object?> shape, Object? json, [Object? was]) =>
      shape is JsonValue
      ? shape.check(json, was: was)
      : shape.check(shape.fromJson(shape.type.check(json)));

  /// [params] as [shape] keeps a call's params: as they are when they
  /// come by that shape, else from their JSON.
  Kept _admitParams(Shape<Object?> shape, Kept params) {
    final v = params.shape != null && identical(params.shape, shape)
        ? shape.check(params.value)
        : _admit(shape, params.json);
    return Kept(v, shape is JsonValue ? null : shape);
  }

  void _removeState(StateDescriptor d, String? key, Cause cause) {
    cause = _inConversation(cause);
    refuseInQuery('remove ${d.name}');
    final e = _liveState(d);
    _checkKey(d, key);
    e.writer.remove(key, tag: cause);
  }

  _StateEntry _liveState(StateDescriptor d) {
    final e = _states[d.name];
    if (e == null || e.descriptor != d) throw StateError('${d.name} is gone');
    return e;
  }

  void _checkKey(StateDescriptor d, String? key) {
    if (d.keyed && (key == null || key.isEmpty)) {
      throw ArgumentError('${d.name} is keyed by ${d.key}: give a key');
    }
    if (!d.keyed && key != null) {
      throw ArgumentError('${d.name} has no keys');
    }
  }

  /// Logs [t]: in brief at debug, and each write and fact made in reply to
  /// a call as an event of the call's span.
  void _logTick(Tick t) {
    _trace.said(t);
    String what(StateChange c) =>
        c.key == null ? c.state : '${c.state}[${c.key}]';
    if (_tickLog.isDebug) {
      _tickLog.debug(
        'tick',
        data: {
          'seq': t.to,
          'changes': [for (final c in t.changes) what(c)],
          'facts': [for (final f in t.facts) f.fact],
        },
      );
    }
    _trace.events(t);
  }

  /// Turns what the hub committed into the registry's tick: names, ids,
  /// causes and the time.
  void _committed(LocalTick local) {
    final tick = _materializeTick(local);
    _logTick(tick);
    _journal.tick(tick);
    _builtAgainst.ticked(tick);
    _retainTick(local, tick);
    if (!_ticks.isClosed) _ticks.add(tick);
  }

  Tick _materializeTick(LocalTick local) {
    final now = clock.now();
    final changes = <StateChange>[
      for (final change in local.changes)
        // Of a state that went, only its removals: a batch that threw puts
        // back what was written before it went.
        if (change.removed || !_retired.contains(change.state))
          keptChange(
            seq: change.seq,
            id: newId(),
            state: _names[change.state]!,
            key: change.key as String?,
            value: change.value,
            previous: change.previous,
            removed: change.removed,
            cause: change.tag! as Cause,
            at: now,
            shape: _shapeOf[change.state]!,
          ),
    ];
    final committed = <FactMessage>[
      for (final event in local.facts)
        if (event.tag case (final String id, final Cause cause))
          keptFact(
            seq: event.seq,
            id: id,
            fact: _names[event.fact]!,
            payload: event.value,
            cause: cause,
            at: now,
            shape: _shapeOf[event.fact]!,
          ),
    ];
    return Tick(
      epoch: epoch,
      from: local.from,
      to: local.to,
      changes: List.unmodifiable(changes),
      facts: List.unmodifiable(committed),
    );
  }

  void _retainTick(LocalTick local, Tick tick) {
    int weigh(Object word, Object? value) =>
        value == null ? 8 : _shapeOf[word]!.weigh(value);
    final replay =
        limits.retainTicks > 0 &&
        limits.historyBytes != 0 &&
        tick.changes.every((c) => _keeps(c.state)) &&
        tick.facts.every((f) => _keeps(f.fact));
    var weight = 0;
    final factWeights = <int>[];
    for (final change in local.changes) {
      // A replacement invalidates the JSON cached for this key.
      final state = _states[_names[change.state]];
      if (state != null && identical(state.local, change.state)) {
        state._json.remove(change.key);
      }
      // Reuse the previous weight when available.
      final at = (change.state, change.key);
      if (!replay) {
        _heldWeights.remove(at);
        continue;
      }
      final before =
          _heldWeights.remove(at) ?? weigh(change.state, change.previous);
      final now = weigh(change.state, change.value);
      if (!change.removed) _heldWeights[at] = now;
      weight += now + before;
    }
    for (final event in local.facts) {
      if (event.tag is! (String, Cause)) continue;
      final bytes =
          replay || (limits.recentPerFact > 0 && _keeps(_names[event.fact]!))
          ? weigh(event.fact, event.value)
          : 0;
      factWeights.add(bytes);
      weight += bytes;
    }
    _retained.add((tick: tick, bytes: weight));
    final charge = weight + 64 * (tick.changes.length + tick.facts.length);
    _track(tick, charge);
    _retainedBytes += weight;
    // A feed must always have a contiguous suffix. Never replay a partial tick.
    while (_retained.isNotEmpty &&
        (!replay ||
            !_fitsHistory(charge) ||
            _retained.length > limits.retainTicks ||
            (_retained.length > 1 && _retainedBytes > limits.retainBytes))) {
      _dropTick();
    }
    _trimHistory();
    _trimPolicyHistory();
    for (final (index, fact) in tick.facts.indexed) {
      _retainFact(fact, factWeights[index]);
    }
  }

  void _retainFact(FactMessage fact, int bytes) {
    if (limits.recentPerFact <= 0 ||
        !_keeps(fact.fact) ||
        !_fitsHistory(bytes + 64)) {
      return;
    }
    final recent = _recent.putIfAbsent(fact.fact, _RecentFacts.new);
    recent.add(fact, bytes);
    _track(fact, bytes + 64);
    _recentById[fact.id] = fact;
    while (recent.length > limits.recentPerFact ||
        (recent.length > 1 && recent.bytes > limits.retainBytes)) {
      _dropFact(fact.fact);
    }
    _trimHistory();
  }

  // --- Reading ---------------------------------------------------------------

  // Each watcher receives changes after its own last read of this state and key.
  final Map<(String, String?), _WatcherCursors> _watchers = {};
  StreamSubscription<Tick>? _watching;

  // Project each change into the representation requested by the watcher.
  final Map<StreamController<Object?>, _WatchProjection> _tell = Map.identity();

  /// The registry was disposed: every watch ends.
  void _endWatchers() {
    for (final set in [..._watchers.values]) {
      for (final out in [...set.keys]) {
        unawaited(out.close());
      }
    }
    _watchers.clear();
    _tell.clear();
    _watching = null;
  }

  void _toWatchers(Tick t) {
    for (final c in t.changes) {
      final set = _watchers[(c.state, c.key)];
      if (set == null) continue;
      for (final e in [...set.entries]) {
        if (c.seq > e.value) e.key.add(_tell[e.key]!(c));
      }
    }
  }

  // --- Facts -----------------------------------------------------------------

  final LinkedHashMap<String, DateTime> _seenFacts = LinkedHashMap();

  bool _say(
    FactDescriptor d,
    LocalFactSayer<Object?> sayer,
    Object? payload,
    String id,
    Cause cause, {
    bool asIs = false,
  }) {
    final entry = _facts[d.name];
    if (entry?.descriptor != d) throw StateError('${d.name} is gone');
    refuseInQuery('say ${d.name}');
    final now = clock.now();
    _forget(_seenFacts, (at) => at, now);
    if (_seenFacts.containsKey(id)) return false;
    final v = asIs
        ? entry!.shape.check(payload)
        : _admit(entry!.shape, payload);
    cause = _inConversation(cause);
    _converse(id, d.name, cause);
    _seenFacts[id] = now;
    if (_seenFacts.length > limits.dedupLimit) {
      _seenFacts.remove(_seenFacts.keys.first);
    }
    sayer.say(v, tag: (id, cause));
    return true;
  }

  /// Drops ids older than the dedup window; the map is in arrival order.
  void _forget<V>(
    LinkedHashMap<String, V> seen,
    DateTime Function(V) at,
    DateTime now,
  ) {
    while (seen.isNotEmpty) {
      final first = seen.entries.first;
      if (now.difference(at(first.value)) < limits.dedupWindow) break;
      seen.remove(first.key);
    }
  }

  // --- Conversations ---------------------------------------------------------

  /// The conversation of each call and fact still remembered, and who set
  /// it going, by its id: what a cause made by hand, naming only its
  /// parent, is found in.
  final LinkedHashMap<String, _ConversationOrigin> _conversations =
      LinkedHashMap();

  void _converse(String id, String word, Cause cause) {
    _conversations[id] = (
      conversation: cause.conversationOf(id),
      origin: cause.originOf(word),
    );
    if (_conversations.length > limits.dedupLimit) {
      _conversations.remove(_conversations.keys.first);
    }
  }

  /// [cause] in its parent's conversation: one made by hand
  /// (`Cause(by, parent: fact.id)`) names its parent only; the registry
  /// finds the conversation that parent is in, or takes the parent as one
  /// that started it. Who set it going is the parent's to say, as far as
  /// the registry remembers it, never the cause's: a message that follows
  /// from nothing is its own origin, whatever it claims.
  Cause _inConversation(Cause cause) {
    final parent = cause.parent;
    if (parent == null) {
      if (cause.origin == null) return cause;
      return Cause(
        cause.by,
        conversation: cause.conversation,
        unresolvedParent: cause.unresolvedParent,
      );
    }
    final known = _conversations[parent];
    final retained = known == null ? message(parent) : null;
    final conversation =
        cause.conversation ??
        known?.conversation ??
        retained?.conversation ??
        parent;
    final origin = known?.origin ?? retained?.origin ?? cause.origin;
    if (conversation == cause.conversation && origin == cause.origin) {
      return cause;
    }
    return Cause(
      cause.by,
      parent: parent,
      unresolvedParent: cause.unresolvedParent,
      conversation: conversation,
      origin: origin,
    );
  }

  /// What the registry still remembers of conversation [id] (SPEC §4): its
  /// calls, the changes and the facts committed in it, each in order. The
  /// message that started it is in it, under its own id.
  Conversation conversation(String id) => Conversation(
    id: id,
    calls: [
      for (final c in _recentCalls.values)
        if (c.cause.conversationOf(c.id) == id) c,
    ],
    changes: [
      for (final t in _retainedTicks)
        for (final c in t.changes)
          if (c.cause.conversationOf(c.id) == id) c,
    ],
    facts: [
      for (final t in _retainedTicks)
        for (final f in t.facts)
          if (f.cause.conversationOf(f.id) == id) f,
    ],
  );

  // --- Use -------------------------------------------------------------------

  late final WordUses _uses = WordUses(
    isWord: (name) => _declared(name) != null,
    perWord: limits.usersPerWord,
    clock: clock,
  );

  /// Who used the exact word [name]:
  /// calls and asks, reads and listeners from outside the build (SPEC
  /// §6.8). What the app's own modules read and watch in this process is
  /// not counted: the compiler knows it. Past uses stay while the word is
  /// defined; current listeners stay until they stop listening.
  List<WordUse> usesOf(String name) => _uses.of(name);

  /// Every name used, and by whom (SPEC §6.8).
  Map<String, List<WordUse>> get usage => _uses.all;

  // --- Built against --------------------------------------------------------

  late final BuiltAgainst _builtAgainst = BuiltAgainst(
    descriptorOf: (word) => descriptorOf(word),
    catalogLog: _catalogLog,
    traced: _traced,
  );

  /// Every word a principal's code was built against that is defined
  /// otherwise now, saying where it breaks (SPEC §6.9). What it is told,
  /// it is told as the code is made (a client); the registry judges it
  /// whenever such a word comes, goes or is defined again. Diagnostics
  /// only: nothing waits on it, nothing is refused by it.
  List<Mismatch> get mismatches => _builtAgainst.mismatches;

  /// A [Mismatch] whenever one is found, breaks otherwise, or ends: then
  /// its breaks are empty (the word keeps its promises again, it is gone,
  /// or none built against it is there any more).
  Stream<Mismatch> get mismatchChanges => _builtAgainst.changes;

  // --- Calls -----------------------------------------------------------------

  final LinkedHashMap<String, _SeenCall> _calls = LinkedHashMap();
  final _completedRetries = <String>{};
  int _dedupBytes = 0;
  final Map<String, _Guard> _guards = {};

  final _records = StreamController<CallRecord>.broadcast();
  final _starts = StreamController<CallStarted>.broadcast();

  late final CallTraces _trace = CallTraces(
    _callLog,
    on: _traced,
    keep: limits.retainTicks,
  );
  late final Journaling _journal = Journaling(epoch: epoch, traces: _trace);

  final Map<String, CallStarted> _running = {};
  final Map<String, JournalDiagnostic> _pendingCalls = {};

  final Queue<JournalDiagnostic> _diagnostics = Queue();
  int _diagnosticBytes = 0;

  final LinkedHashMap<String, CallRecord> _recentCalls = LinkedHashMap();
  int _recentCallBytes = 0;

  /// What happened, at the level of use (SPEC §9.3): every call as it
  /// begins and as it ends, refused ones too, every fact said, and every
  /// state written in a conversation, in one order. It keeps nothing: a
  /// host that must not lose it writes it where it lasts. Nothing of it is
  /// made while no one listens.
  Stream<JournalEntry> get journal => _journal.stream;

  /// Captures selected independent writes until the returned handle is disposed.
  IHandle captureStateWrites(Iterable<String> words) =>
      Disposer(_journal.capture(words.toSet()));

  /// Every finished call (SPEC §9).
  Stream<CallRecord> get calls => _records.stream;

  /// Every call whose handler begins, as it begins (SPEC §9); its end comes
  /// on [calls]. A query is not told, as it is not recorded.
  Stream<CallStarted> get callStarts => _starts.stream;

  /// The calls whose handlers run now, oldest first: one that timed out
  /// too, until its handler ends.
  List<CallStarted> get running => List.unmodifiable(_running.values);

  void _remember(CallRecord record) {
    // Replace a timeout with its late result, including its accounting.
    if (_recentCalls.containsKey(record.id)) _dropCall(record.id);
    if (limits.retainTicks > 0 && _keeps(record.command)) {
      final bytes = recordWeight(record);
      if (_fitsHistory(bytes + 64)) {
        _recentCalls[record.id] = record;
        _recentCallBytes += bytes;
        _track(record, bytes + 64);
        while (_recentCalls.length > limits.retainTicks ||
            (_recentCalls.length > 1 &&
                _recentCallBytes > limits.retainBytes)) {
          _dropCall(_recentCalls.keys.first);
        }
        _trimHistory();
      }
    }
    _journal.ended(record);
    _records.add(record);
  }

  /// A finished call still remembered (as many as ticks are retained), by
  /// its id: what a cause's parent leads to.
  CallRecord? callRecord(String id) => _recentCalls[id];

  /// Why [state] (of [key]) is as it is: its value, its last change still
  /// retained (when, on whose behalf, through what), and the calls that led
  /// to it, nearest first, as far as they are remembered: at most ten, and
  /// [Explanation.trailCut] says the trail goes further back than given.
  Explanation explain(
    String state, {
    String? key,
    Principal? by,
    int historyCount = 0,
  }) {
    final change = lastChange(state, key: key);
    final path = _pathFrom(change?.cause, by: by);
    final gap =
        change == null && _forgottenChanges.contains((state: state, key: key))
        ? 'last change is not retained'
        : path.gap;
    return Explanation(
      state: state,
      key: key,
      value: read(state, key: key),
      change: change,
      forgotten:
          change == null &&
          _forgottenChanges.contains((state: state, key: key)),
      trail: path.trail,
      trailCut: gap != null,
      gap: gap,
      history: history(state, key: key, count: historyCount.clamp(0, 100)),
    );
  }

  /// The last committed change of [state] (of [key]) still retained, or
  /// null: with its cause, it says why the state is as it is.
  StateChange? lastChange(String state, {String? key}) {
    for (final t in _newestTicksFirst) {
      for (final c in t.changes.reversed) {
        if (c.state == state && c.key == key) return c;
      }
    }
    return null;
  }

  // --- Lifetime --------------------------------------------------------------

  /// What goes before the registry does, the last given first: its
  /// participants and their sessions ([RawRegistry.beforeDispose]).
  final List<void Function()> _beforeDispose = [];
  bool _disposing = false;

  /// Ends every participant and session of it, the last made first, so
  /// their words, owners and connections go with it; then closes the
  /// streams and stops the timers.
  Future<void> dispose() async {
    if (_disposing) return;
    _notice('parlance.host', 'host.ended');
    _disposing = true;
    _wordAccess.clear();
    _accessRevisions.clear();
    for (final f in _beforeDispose.reversed) {
      try {
        f();
      } on Object catch (e, st) {
        _onError(e, st);
      }
    }
    _beforeDispose.clear();
    _clearHistory();
    for (final s in [..._streams.keys]) {
      _undefine(s);
    }
    await Future.wait([
      _closeStreamEvents(),
      _ticks.close(),
      _availability.close(),
      _accessChanges.close(),
      _grants.close(),
      _accessWarnings.close(),
      _hub.dispose(),
      _catalog.close(),
      _builtAgainst.dispose(),
      _records.close(),
      _starts.close(),
      _journal.close(),
    ]);
    _clearHistory();
    _heldWeights.clear();
    _participantAccess.clear();
    _activeReaders.clear();
    _policyHistory.clear();
    _policyBytes = 0;
    _trace.clear();
    _states.clear();
    _commands.clear();
    _facts.clear();
    _streams.clear();
    _names.clear();
    _shapeOf.clear();
    _retired.clear();
    _guards.clear();
    _streamReaders.clear();
    _streamLeases.clear();
  }

  void _clearHistory() {
    _pendingCalls.clear();
    _diagnostics.clear();
    _diagnosticBytes = 0;
    _history.clear();
    _historyBytes = 0;
    _calls.clear();
    _completedRetries.clear();
    _dedupBytes = 0;
    _recentCalls.clear();
    _recentCallBytes = 0;
    _retained.clear();
    _retainedBytes = 0;
    _recent.clear();
    _recentById.clear();
    _conversations.clear();
    _forgottenChanges.clear();
    _running.clear();
  }
}
