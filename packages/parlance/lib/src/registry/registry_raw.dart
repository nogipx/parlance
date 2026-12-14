part of 'registry.dart';

/// What the registry does on behalf of whoever it is told (SPEC §22):
/// defines words with no vocabulary to keep them in, calls and writes as
/// any principal, guards every command. The package's own, for what it
/// builds on the registry (participants, sessions, views, tests); not
/// exported, so a host's code reaches the registry through participants
/// only, as the one each part is.
extension RawRegistry on Registry {
  /// Runs [f] when the registry is disposed, before it closes: what holds
  /// it (its participants) goes first.
  void beforeDispose(void Function() f) => _beforeDispose.add(f);

  /// [command]'s whyNot may answer otherwise without a tick (SPEC §6.5).
  void whyNotChanged(String command) {
    _availabilityMoved++;
    _notice(command, 'availability.changed');
    if (!_availability.isClosed) _availability.add(command);
  }

  /// Why [command] cannot run now (it is not there, or its owner says it
  /// is unavailable), or null when it can. Guards are not asked: they judge
  /// a call, not a command.
  String? whyNot(String command) {
    final stream = _streams[command];
    if (stream != null) return stream.whyNot?.call();
    final c = _commands[command];
    if (c == null) return 'no command $command';
    return c.whyNot?.call();
  }

  /// Whether [by] can use the word [name] now (SPEC §6.5): missing from
  /// the catalog, not permitted to it, a command unavailable now, or
  /// ready.
  WordStatus statusOf(String name, {required Principal by}) {
    if (_commands[name] case final command?) {
      if (_accessFor(name, by) == Access.deny) return const WordNotPermitted();
      if (command.whyNot?.call() case final why?) return WordUnavailable(why);
      return const WordReady();
    }
    if (_streams[name] case final stream?) {
      if (!mayRead(by, name)) return const WordNotPermitted();
      if (stream.whyNot?.call() case final why?) return WordUnavailable(why);
      return const WordReady();
    }
    if (!_states.containsKey(name) && !_facts.containsKey(name)) {
      return const WordMissing();
    }
    return mayRead(by, name) ? const WordReady() : const WordNotPermitted();
  }

  /// [statusOf] now, then when its descriptor, access or availability changes.
  Stream<WordStatus> statusChanges(String name, {required Principal by}) {
    late StreamController<WordStatus> out;
    StreamSubscription<CatalogChange>? catalog;
    StreamSubscription<Tick>? ticks;
    StreamSubscription<String>? availability;
    WordStatus? last;
    void tell() {
      final now = statusOf(name, by: by);
      if (now == last) return;
      last = now;
      out.add(now);
    }

    out = StreamController<WordStatus>(
      onListen: () {
        tell();
        // It ends with the registry.
        catalog = catalogChanges.listen((_) => tell(), onDone: out.close);
        ticks = this.ticks.listen((_) => tell());
        availability = whyNotChanges.listen((_) => tell());
      },
      onCancel: () async {
        await catalog?.cancel();
        await ticks?.cancel();
        await availability?.cancel();
      },
    );
    return out.stream;
  }

  /// Whether [by] may read state [name]'s values, or hear fact [name], over
  /// remote and MCP (its `readers`); true for a word there is
  /// not.
  bool mayRead(Principal by, String name, {WordRole? asRole}) =>
      _accessFor(name, by, asRole: asRole) != Access.deny;

  /// Owns the revisions used by queued local reads or by a served session.
  IHandle observeAccess(Principal who) {
    final by = who.whole;
    final active = _activeReaders[by];
    if (active == null) {
      _activeReaders[by] = _recoverRevisions(by);
    } else {
      active.users++;
    }
    return Disposer(() {
      final reader = _activeReaders[by]!;
      if (--reader.users == 0) _activeReaders.remove(by);
    });
  }

  /// Live grants arrive synchronously, including on hosts with no history.
  Stream<(String, int)> readGrantsFor(Principal by) =>
      _grants.stream.where((g) => g.grants(by)).map((g) => (g.word, g.seq));

  /// Metadata still owned by live readers and by the reconnect window.
  ({int readers, int changes, int bytes}) get accessHistoryUsage => (
    readers: _activeReaders.length,
    changes: _policyHistory.length,
    bytes: _policyBytes,
  );

  /// Last read grant per word since the cursor, or null if history ran out.
  Map<String, int>? readGrantsSince(Principal by, int since) =>
      since <= _forgottenPolicySeq
      ? null
      : {
          for (final g in _policyHistory)
            if (g.seq >= since && g.grants(by)) g.word: g.seq,
        };

  /// An actual read or listener admission; unlike status, records warn rules.
  bool checkRead(
    Principal by,
    String name, {
    WordRole? asRole,
    AccessOperation operation = AccessOperation.read,
    Cause? cause,
  }) {
    if (!mayRead(by, name, asRole: asRole)) return false;
    _warnAccess(name, by, operation, cause: cause);
    return true;
  }

  /// Host-only mutation, reached through Host rather than participant APIs.
  void setWordAccess(WordAddress address, WordAccess? access) =>
      _setAccess(address, access);

  /// Installs the host's restriction on the words this participant consumes.
  void setParticipantAccess(
    Principal who,
    Map<WordAddress, WordRole>? allowed,
  ) => _setParticipantAccess(who, allowed);

  /// The catalog as [by] sees it: [describe], with what [by] may call
  /// (`access`: command to allow, warn or deny), the commands that cannot
  /// run now, and why (`unavailable`), and the states whose values it may
  /// not read and the facts it may not hear (`unreadable`).
  Map<String, Object?> describeFor(Principal by) => {
    ..._describe(by),
    if (_unreadable(by) case final u when u.isNotEmpty) 'unreadable': u,
    'access': {
      for (final c in _commands.values)
        c.descriptor.name: _accessFor(c.descriptor.name, by).name,
    },
    'unavailable': unavailable,
  };

  /// The commands that cannot run now, and why their owners say so.
  Map<String, String> get unavailable => {
    for (final name in [..._commands.keys, ..._streams.keys])
      name: ?whyNot(name),
  };

  /// [unavailable] as it is after the last tick: what every session's
  /// feed tells after a tick, the checks asked once for all of them until
  /// the next tick, a catalog change or an owner's word moves them.
  Map<String, String> get unavailableAfterTick {
    if (_unavailableNow case (
      :final seq,
      :final moved,
      :final why,
    ) when seq == this.seq && moved == _availabilityMoved) {
      return why;
    }
    final why = Map<String, String>.unmodifiable(unavailable);
    _unavailableNow = (seq: seq, moved: _availabilityMoved, why: why);
    return why;
  }

  /// Defines a state; the returned writer is its only write handle.
  ///
  /// Given a [shape] that keeps its values as they are, the registry keeps
  /// them so (SPEC §18) and the writer takes Dart values; else it keeps
  /// JSON, and the writer takes JSON.
  RawStateWriter defineState(
    StateDescriptor d, {
    required Principal by,
    Shape<Object?>? shape,
  }) {
    _checkFree(d.name);
    _checkKnown(d);
    _checkAccess(d);
    final kept = shape != null && shape.keptAsIs ? shape : null;
    final keep = kept ?? JsonValue(d.type);
    final local = LocalKeyedState<String?, Object?>(
      hub: _hub,
      equals: keep.equals,
    );
    _names[local] = d.name;
    _shapeOf[local] = keep;
    _states[d.name] = _StateEntry(d, local, keep);
    _announce(DescriptorAdded(d));
    return RawStateWriter._(this, d, by, kept);
  }

  /// Defines a command served by [handler]; dispose the handle to remove it.
  IHandle defineCommand(
    CommandDescriptor d,
    CommandHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? returns,
  }) {
    _checkFree(d.name);
    _checkKnown(d);
    _checkAccess(d);
    final local = LocalCommand<CommandCall, Object?>();
    _commands[d.name] = _CommandEntry(
      d,
      local,
      local.serve(handler),
      whyNot,
      params: params,
      returns: returns,
    );
    _announce(DescriptorAdded(d));
    return Disposer(() => _undefine(d.name));
  }

  /// Defines a query answered by [handler] (SPEC §6.6); dispose the handle
  /// to remove it.
  IHandle defineQuery(
    QueryDescriptor d,
    CommandHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? returns,
  }) {
    _checkFree(d.name);
    _checkKnown(d);
    _checkAccess(d);
    final local = LocalCommand<CommandCall, Object?>();
    _commands[d.name] = _CommandEntry(
      d,
      local,
      local.serve(handler),
      whyNot,
      params: params,
      returns: returns,
    );
    _announce(DescriptorAdded(d));
    return Disposer(() => _undefine(d.name));
  }

  /// Defines a fact; the returned sayer belongs to the definer.
  ///
  /// Given a [shape] that keeps its payloads as they are, the registry
  /// keeps them so (SPEC §18) and the sayer takes Dart values; else
  /// JSON.
  RawFactSayer defineFact(
    FactDescriptor d, {
    required Principal by,
    Shape<Object?>? shape,
  }) {
    _checkFree(d.name);
    _checkKnown(d);
    _checkAccess(d);
    final kept = shape != null && shape.keptAsIs ? shape : null;
    final keep = kept ?? JsonValue(d.type);
    final local = LocalFact<Object?>(hub: _hub);
    _facts[d.name] = _FactEntry(d, local, keep);
    _names[local] = d.name;
    _shapeOf[local] = keep;
    _announce(DescriptorAdded(d));
    return RawFactSayer._(
      this,
      d,
      by,
      local.claim(),
      definer: true,
      shape: kept,
    );
  }

  /// Runs [body] synchronously and commits everything it wrote as one tick
  /// (SPEC §7). Batches nest; the outermost commits.
  void batch(void Function() body) {
    try {
      _hub.batch(body);
    } finally {
      if (!_hub.writing && _retired.isNotEmpty) {
        for (final local in [..._retired]) {
          _retire(local);
        }
        _retired.clear();
      }
    }
  }

  /// The exact word named [name] as it is defined now;
  /// null when there is none.
  Descriptor? descriptorOf(String name, {Principal? by}) {
    final d = _declared(name);
    return d == null ? null : _effective(d, by: by);
  }

  /// The value of [state] (of [key]); inside a batch, the batch's own
  /// writes count (SPEC §7). Null when there is none.
  Object? read(String state, {String? key}) {
    final e = _states[state];
    return e?.jsonOf(key, e.local.read(key));
  }

  /// [read] as [shape] has it (SPEC §18): the value itself when the
  /// registry keeps it by [shape], else its JSON decoded.
  T? readAs<T>(String state, Shape<T> shape, {String? key}) {
    final e = _states[state];
    if (e == null) return null;
    final v = e.local.read(key);
    if (v == null) return null;
    return identical(e.shape, shape)
        ? v as T
        : decodeKnown(shape, e.jsonOf(key, v));
  }

  /// [readAll] as [shape] has it, as [readAs] reads each value: the value
  /// itself when the registry keeps it by [shape]; one that cannot be read
  /// is left out.
  Map<String?, T> readAllAs<T>(String state, Shape<T> shape) {
    final e = _states[state];
    if (e == null) return const {};
    if (identical(e.shape, shape)) {
      return {
        for (final MapEntry(:key, :value) in e.local.values.entries)
          if (value != null) key: value as T,
      };
    }
    return decodeAllKnown(shape, readAll(state));
  }

  /// Whether [state] (of [key]) has a committed value.
  bool has(String state, {String? key}) =>
      _states[state]?.local.has(key) ?? false;

  /// Every committed value of [state], by key (null for an unkeyed one).
  Map<String?, Object?> readAll(String state) {
    final e = _states[state];
    if (e == null) return const {};
    if (e.shape is JsonValue) return e.local.values;
    return {
      for (final MapEntry(:key, :value) in e.local.values.entries)
        key: e.jsonOf(key, value),
    };
  }

  /// The value of [state] (of [key]) now, then on every change; null when
  /// there is none.
  Stream<Object?> watch(String state, {String? key}) =>
      _watch(state, key, () => read(state, key: key), (c) => c.value);

  /// [watch] as [shape] has it (SPEC §18).
  Stream<T?> watchAs<T>(String state, Shape<T> shape, {String? key}) =>
      _watch<T>(
        state,
        key,
        () => readAs(state, shape, key: key),
        (c) => c.removed ? null : _valueAs(c, shape),
      );

  static const Object _other = Object();

  T? _valueAs<T>(StateChange c, Shape<T> shape) {
    final kept = keptValueOf(c, shape, _other);
    return identical(kept, _other) ? decodeKnown(shape, c.value) : kept as T?;
  }

  T _payloadAs<T>(FactMessage m, Shape<T> shape) {
    final kept = keptPayloadOf(m, shape, _other);
    return (identical(kept, _other) ? decodeWith(shape, m.payload) : kept) as T;
  }

  Stream<V?> _watch<V>(
    String state,
    String? key,
    V? Function() now,
    V? Function(StateChange c) of,
  ) {
    final at = (state, key);
    late StreamController<V?> out;
    out = StreamController<V?>(
      onListen: () {
        out.add(now());
        _tell[out] = of;
        // Ticks committed before it read are on their way to the others'
        // listener still: what it read is newer than they are.
        (_watchers[at] ??= {})[out] = seq;
        _watching ??= ticks.listen(_toWatchers, onDone: _endWatchers);
      },
      onCancel: () {
        _tell.remove(out);
        final set = _watchers[at];
        if (set == null) return;
        set.remove(out);
        if (set.isEmpty) _watchers.remove(at);
        if (_watchers.isEmpty) {
          _watching?.cancel();
          _watching = null;
        }
      },
    );
    return out.stream;
  }

  /// [facts] as [shape] has them (SPEC §18); one whose payload [shape]
  /// cannot read is not heard (SPEC §25.2).
  Stream<(T, FactMessage)> factsAs<T>(String fact, Shape<T> shape) =>
      facts(fact: fact).expand((m) {
        try {
          return [(_payloadAs(m, shape), m)];
        } on Object {
          return const [];
        }
      });

  /// Facts as they are committed, of [fact] only when given.
  Stream<FactMessage> facts({String? fact}) {
    if (fact == null) return ticks.expand((t) => t.facts);
    return ticks.expand(
      (tick) => tick.facts.where((event) => event.fact == fact),
    );
  }

  /// The last [n] facts of [fact], oldest first.
  List<FactMessage> recent(String fact, [int? n]) {
    final q = _recent[fact];
    if (q == null || (n != null && n <= 0)) return const [];
    final all = q.toList();
    return n == null || n >= all.length ? all : all.sublist(all.length - n);
  }

  /// The fact of id [id] among those kept, or null: what follows from it
  /// (a remote participant's answer to it) takes its cause.
  FactMessage? recentFact(String id) => _recentById[id];

  /// Whether this cursor is covered by retained ticks.
  bool canResumeFeed(String? epoch, int? since) =>
      epoch == this.epoch &&
      since != null &&
      since <= seq &&
      (since == seq ||
          (_retained.isNotEmpty && _retained.first.tick.from <= since + 1));

  /// The feed (SPEC §12): resumes after `since` of [epoch] when it is still
  /// retained, else starts with a snapshot.
  Stream<FeedItem> feed({String? epoch, int? since}) {
    late StreamController<FeedItem> out;
    StreamSubscription<Tick>? sub;
    out = StreamController<FeedItem>(
      onListen: () {
        var last = seq;
        if (since != null && canResumeFeed(epoch, since)) {
          for (final t in _retainedTicks) {
            if (t.to > since) out.add(t);
          }
        } else {
          out.add(
            Snapshot(
              epoch: this.epoch,
              seq: seq,
              states: {for (final e in _states.keys) e: readAll(e)},
              factsLost: since != null,
            ),
          );
        }
        sub = ticks.listen((t) {
          if (t.to <= last) return;
          last = t.to;
          out.add(t);
        }, onDone: out.close);
      },
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  /// [by] read [word] once, from outside the build: a session's read of a
  /// fact's recent ones or a state's why, an agent's read (SPEC §6.8).
  /// Calls and asks are counted by the registry itself.
  void usedBy(String word, Principal by) => _uses.read(word, by);

  /// [by]'s code was built against [schemas], each word's schema entry by
  /// name (SPEC §6.9): judged now, and whenever one is defined again,
  /// until the handle is disposed. A word told again is held to the
  /// newest; one past [builtPerPrincipal] is not kept.
  IHandle builtAgainst(
    Principal by,
    Map<String, Object?> schemas, {
    String? from,
  }) => _builtAgainst.tell(by, schemas, from: from);

  /// The schema told it under [print], a fingerprint (SPEC §25.4); null
  /// when it knows none.
  Object? knownSchema(String print) => _builtAgainst.knownSchema(print);

  /// [by] listens to [word] until the handle is disposed: a session's
  /// subscription (SPEC §6.8). Null while there is no word of that name:
  /// ask again when one comes (`catalogChanges`).
  IHandle? listenedBy(String word, Principal by) => _uses.listening(word, by);

  /// Calls [command] on behalf of [by] (SPEC §9). A repeated [id] within
  /// the dedup window reuses its result or refuses an evicted reply
  /// without dispatching again while its ID is still remembered. A call made by a handler passes [cause]; without it,
  /// the call starts a new chain. When [cancel] is cancelled first, the
  /// call answers `cancelled` ([CallCancelled]); cancelled already, it does
  /// not run.
  Future<CallResult<Object?>> call(
    String command,
    Map<String, Object?> params, {
    required Principal by,
    String? id,
    Cause? cause,
    CancellationToken? cancel,
  }) => callKept(
    command,
    Kept.json(params),
    by: by,
    id: id,
    cause: cause,
    cancel: cancel,
  );

  /// [call] with [params] as their shape has them (SPEC §18): a command
  /// that keeps its params by that shape takes them as they are.
  Future<CallResult<Object?>> callKept(
    String command,
    Kept params, {
    required Principal by,
    String? id,
    Cause? cause,
    CancellationToken? cancel,
  }) {
    if (_commands.containsKey(command)) _uses.called(command, by);
    final callId = id ?? newId();
    final callCause = _inConversation(cause ?? Cause(by));
    _converse(callId, command, callCause);
    final query = _commands[command]?.query ?? false;
    Future<CallResult<Object?>> execute([_SeenCall? retry]) => _Invocation(
      this,
      callId,
      command,
      params,
      callCause,
      record: !query,
      retry: retry,
    ).run(cancel);

    // Queries bypass retry tracking and may run inside another query.
    if (query) return execute();
    refuseInQuery('call $command');
    final now = clock.now();
    while (_calls.isNotEmpty &&
        now.difference(_calls.values.first.at) >= limits.dedupWindow) {
      _forgetRetry(_calls.keys.first);
    }
    if (_calls[callId] case final seen?) {
      _decision(callId, command, callCause, 'retry', {'requested': command});
      if (seen.params == null && seen.by == by && seen.command == command) {
        return seen.result;
      }
      if (!seen.matches(command, by, params)) {
        _decision(callId, command, callCause, 'idConflict');
        return Future.value(
          CallRefused(
            Refusal.idConflict,
            'id $callId was given to another call',
          ),
        );
      }
      if (_accessFor(command, by, asRole: WordRole.command) == Access.deny) {
        return Future.value(
          CallRefused(Refusal.notPermitted, '$by may not call $command'),
        );
      }
      _warnAccess(
        command,
        by,
        AccessOperation.call,
        id: callId,
        cause: callCause,
      );
      _decision(callId, command, callCause, 'reused');
      return seen.wait(_commands[command]?.descriptor.deadline, cancel);
    }
    if (id == null || limits.dedupLimit <= 0) return execute();
    final retained = params.shape == null
        ? Kept.json(freezeJson(params.json))
        : params;
    final bytes = keptWeight(retained);
    if (!_makeRetryRoom(bytes)) {
      return Future.value(
        const CallRefused(
          Refusal.unavailable,
          'Retry parameter budget exhausted before dispatch',
        ),
      );
    }
    // Reserve before dispatch so a reentrant retry sees the same future.
    final first = Completer<CallResult<Object?>>();
    final seen = _SeenCall(now, command, retained, by, first.future, bytes);
    _calls[callId] = seen;
    _dedupBytes += bytes;
    if (_calls.length > limits.dedupLimit) _forgetRetry(_calls.keys.first);
    _watchRetry(callId, seen, first.future);
    first.complete(execute(seen));
    return first.future;
  }

  /// Adds a guard (SPEC §10), asked for every call in the order guards
  /// were added.
  IHandle addGuard(String id, GuardCheck check) =>
      _registerGuard(_LocalGuard(id, check));

  /// Adds a guard whose check another makes across a connection (SPEC
  /// §22.4): asked in its turn with the guards; no answer within [timeout]
  /// denies.
  IHandle addAskedGuard(
    String id,
    Future<String?> Function(PendingCall call) ask, {
    Duration timeout = const Duration(seconds: 2),
    bool Function(String command)? judges,
  }) => _registerGuard(_AskedGuard(id, ask, timeout, judges));

  IHandle _registerGuard(_Guard guard) {
    final id = guard.id;
    if (_guards.containsKey(id)) throw StateError('guard $id exists');
    _guards[id] = guard;
    return Disposer(() {
      if (identical(_guards[id], guard)) _guards.remove(id);
    });
  }
}
