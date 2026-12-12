part of 'engine.dart';

/// A link that runs: its triggers heard, its runs one at a time.
final class _Active {
  _Active(this.links, this.link, [this.rule]);
  final Rule<Object?>? rule;

  final Links links;
  final Link link;
  final List<StreamSubscription<Object?>> _subs = [];
  final Set<Timer> _timers = {};

  /// When each throttle key last let a run go, and for how long it holds
  /// the next back: one past its hold is forgotten, so a throttle per
  /// sender keeps only the senders it holds back now.
  final Map<String, ({DateTime at, Duration every})> _throttled = {};

  /// The runs waiting their turn, each with what tells its end.
  final List<(void Function(), Completer<String?>)> _queue = [];
  Timer? _pending;
  bool _running = false;
  int _holding = 0;
  RuleOutcome? _last;
  SkipReason? _skipReason;
  String? _failure;

  void _record(RuleOutcome outcome, {SkipReason? skip, String? failure}) {
    _last = outcome;
    _skipReason = skip;
    _failure = failure;
  }

  void _error(Object error, StackTrace trace) {
    _record(RuleOutcome.failed, failure: error.toString());
    links._err(error, trace);
  }

  void _skip(SkipReason reason) {
    _record(RuleOutcome.skipped, skip: reason);
    try {
      links.onSkip?.call((id: link.id, reason: reason));
    } on Object catch (e, st) {
      links._err(e, st);
    }
  }

  void _cancelPending() {
    if (_pending case final timer?) {
      _pending = null;
      timer.cancel();
      _skip(SkipReason.superseded);
    }
  }

  bool _stopped = false;

  /// Completes when the link stops: a run waiting in a step ends then.
  Completer<void>? _halt;

  // Keep the stop listener only for the current step. Attaching every call
  // to a single unfinished future would retain all runs until disposal.
  Future<T?> _untilStopped<T>(Future<T> work) async {
    if (_stopped) return null;
    final halt = _halt = Completer<void>();
    try {
      return await Future.any([work, halt.future.then<T?>((_) => null)]);
    } finally {
      _halt = null;
    }
  }

  void _schedule(void Function() go) {
    if (_stopped) return;
    if (rule?._debounce case final delay?) {
      _cancelPending();
      _pending = Timer(delay, () {
        _pending = null;
        if (!_stopped) go();
      });
    } else {
      go();
    }
  }

  IRawParticipant get _p => links.participant;

  Set<String> get _reads => {
    ...?link.only?.reads,
    ...?link.button?.lit?.reads,
    if (rule case final r?)
      for (final c in r._conditions) c.state,
  };

  bool _conditionsHold() {
    final conditions = rule?._conditions;
    if (conditions != null && conditions.isNotEmpty) {
      if (!_p.synced) return false;
      for (final requirement in conditions) {
        if (_p.status(requirement.state) is! WordReady ||
            !requirement.matches(_p)) {
          return false;
        }
      }
    }
    return link.only == null || links._holds(link.only!);
  }

  void start() {
    final reads = _reads;
    if (reads.isNotEmpty) {
      _subs.add(
        _p.changes(reads).listen((_) {
          if (link.button != null) links._showButtons();
        }, onError: _error),
      );
    }
    if (link.button != null) {
      for (final step in Links._firstCall(link)) {
        _subs.add(
          _p
              .statusChanges(step.command)
              .listen((_) => links._showButtons(), onError: _error),
        );
      }
    }
    for (final t in link.triggers) {
      if (t is ExtensionTrigger) {
        final e = links._extensionOf(t);
        final base = links._translated[t]!;
        _hear(
          base,
          as: t.throttles.isEmpty ? base.throttles : t.throttles,
          accept: e.accept == null ? null : (d) => e.accept!(d, t.raw),
        );
      } else {
        _hear(
          t,
          as: rule?._throttle == null
              ? t.throttles
              : [Throttle(rule!._throttle!)],
        );
      }
    }
  }

  void _hear(
    Trigger t, {
    required List<Throttle> as,
    Object? Function(Object? data)? accept,
  }) {
    void fireWith(Object? data, {Cause? cause, String? id}) {
      final Object? d;
      try {
        d = accept == null ? data : accept(data);
      } on Object catch (e, st) {
        _error(e, st);
        return;
      }
      if (d == null && accept != null) return _skip(SkipReason.condition);
      final source = switch (t) {
        FactTrigger(:final fact) => fact,
        StateTrigger(:final state) => state,
        _ => null,
      };
      final revision = source == null ? null : _p.accessRevision(source);
      _schedule(() {
        if (_stopped) return;
        try {
          if (source != null &&
              (_p.accessRevision(source) != revision ||
                  _p.status(source) is! WordReady ||
                  !_p.synced)) {
            return _skip(SkipReason.accessChanged);
          }
          if (rule?._hold == null && rule?._filter?.call(d) == false) {
            return _skip(SkipReason.condition);
          }
          unawaited(
            fire(
              t,
              d,
              cause: cause,
              id: id,
              throttles: as,
            ).then<void>((_) {}, onError: _error),
          );
        } on Object catch (e, st) {
          _error(e, st);
        }
      });
    }

    switch (t) {
      case FactTrigger(:final fact, :final where):
        if (rule case final typed?) {
          _subs.add(
            _p.factsAs(fact, typed._shape).listen((event) {
              fireWith(event.$1, cause: event.$2.cause, id: event.$2.id);
            }, onError: _error),
          );
          return;
        }
        _subs.add(
          _p.facts(fact).listen((m) {
            if (where.matches(m.payload)) {
              fireWith(m.payload, cause: m.cause, id: m.id);
            } else {
              _skip(SkipReason.condition);
            }
          }, onError: _error),
        );
      case StateTrigger():
        _watchState(t, fireWith);
      case EveryTrigger(:final interval):
        _timers.add(
          Timer.periodic(interval, (_) => fireWith(<String, Object?>{})),
        );
      case ButtonTrigger():
        break;
      case ExtensionTrigger():
        throw StateError('an extension stands for one links know');
    }
  }

  void _watchState(
    StateTrigger t,
    void Function(Object? data, {Cause? cause, String? id}) fireWith,
  ) {
    Object? previous;
    Timer? holding;
    var held = false;
    final shape = rule?._shape ?? const JsonValue(AnyType());
    final duration = rule?._hold ?? t.holdFor;
    final predicate = rule?._hold == null ? null : rule?._filter;
    StateEvent<Object?>? candidate;

    void cancelHold() {
      if (holding case final h?) {
        h.cancel();
        _timers.remove(h);
        _holding--;
        holding = null;
      }
      candidate = null;
      held = false;
    }

    void emit(Object? before, StateEvent<Object?> event) {
      fireWith(
        rule != null
            ? event.value
            : {
                'state': t.state,
                'key': ?t.key,
                'value': event.value,
                'previous': before,
              },
        id: event.id,
        cause: event.cause,
      );
    }

    void observe(StateEvent<Object?> event) {
      final before = previous;
      final value = previous = event.value;
      if (value == null) {
        cancelHold();
        _cancelPending();
        return;
      }
      if (event.id == null || before == null) {
        if (before != null && shape.equals(before, value)) return;
        cancelHold();
        _cancelPending();
        if (!t.already || !t.holds(value)) return;
      } else if (predicate != null) {
        if (!predicate(value)) {
          cancelHold();
          _cancelPending();
          return _skip(SkipReason.condition);
        }
        if (held) return;
        if (holding != null) {
          candidate = event;
          return;
        }
      } else if (rule == null) {
        if (!t.holds(value)) cancelHold();
        if (!t.fires(before, value)) return;
      }
      if (duration == null) return emit(before, event);
      cancelHold();
      candidate = event;
      final revision = _p.accessRevision(t.state);
      _holding++;
      late final Timer timer;
      timer = Timer(duration, () {
        _holding--;
        _timers.remove(timer);
        holding = null;
        final due = candidate!;
        candidate = null;
        if (_stopped) return;
        if (_p.accessRevision(t.state) != revision ||
            !_p.synced ||
            _p.status(t.state) is! WordReady) {
          return _skip(SkipReason.accessChanged);
        }
        held = true;
        emit(before, due);
      });
      _timers.add(holding = timer);
    }

    _subs.add(
      _p.watchEvents(t.state, shape, key: t.key).listen((event) {
        if (_stopped) return;
        try {
          observe(event);
        } on Object catch (e, st) {
          cancelHold();
          _cancelPending();
          _error(e, st);
        }
      }, onError: _error),
    );
  }

  /// Fires the link with [data], from the message [id] of [cause]: it
  /// runs unless a throttle, its only or its mode hold it back. With
  /// [wait], answers when the run ended: null when it did all, else why
  /// not; else at once.
  Future<String?> fire(
    Trigger t,
    Object? data, {
    Cause? cause,
    String? id,
    List<Throttle>? throttles,
    bool wait = false,
  }) async {
    if (_stopped) return 'stopped';
    final now = _p.clock.now();
    final keys = <String>[];
    for (final (i, th) in (throttles ?? t.throttles).indexed) {
      final key = '$i:${th.per == null ? '' : jsonAt(data, th.per!)}';
      final last = _throttled[key]?.at;
      if (last != null && now.difference(last) < th.every) {
        _skip(SkipReason.throttled);
        return 'not again so soon';
      }
      keys.add(key);
    }
    if (!_conditionsHold()) {
      _skip(SkipReason.condition);
      return link.only == null
          ? 'state condition failed'
          : 'only when ${link.only}';
    }
    if (_running && link.mode == RunMode.single) {
      _skip(SkipReason.busy);
      return 'already running';
    }
    if (_running &&
        link.mode == RunMode.queue &&
        _queue.length >= link.queueLimit) {
      _skip(SkipReason.full);
      return 'its queue is full';
    }
    final conversation = id == null ? null : links._conversation(cause, id);
    if (conversation != null && !links._mayStart(conversation)) {
      links._err(
        StateError(
          'link ${link.id}: more than ${links.conversationLimit} runs '
          'followed from $conversation; stopped',
        ),
      );
      _skip(SkipReason.conversationLimit);
      return 'too many runs from one message';
    }
    final held = throttles ?? t.throttles;
    for (final (i, k) in keys.indexed) {
      _throttled[k] = (at: now, every: held[i].every);
    }
    if (_throttled.length > 256) {
      _throttled.removeWhere((_, v) => now.difference(v.at) >= v.every);
    }
    final done = Completer<String?>();
    final source = switch (t) {
      FactTrigger(:final fact) => fact,
      StateTrigger(:final state) => state,
      _ => null,
    };
    final revisions = {
      for (final word in {..._reads, ?source}) word: _p.accessRevision(word),
    };
    void go() => unawaited(_run(data, id, conversation, done, revisions));
    if (_running) {
      if (link.mode == RunMode.latest && _queue.isNotEmpty) {
        _queue.removeLast().$2.complete('superseded');
        _skip(SkipReason.superseded);
      }
      _queue.add((go, done));
    } else {
      go();
    }
    return wait ? done.future : null;
  }

  Future<void> _run(
    Object? data,
    String? parent,
    String? conversation,
    Completer<String?> done,
    Map<String, int> revisions,
  ) async {
    _running = true;
    _record(RuleOutcome.started);
    String? why;
    try {
      why = await _steps(data, parent, conversation, revisions);
    } on Object catch (e, st) {
      why = '$e';
      links._err(e, st);
    }
    _record(
      why == null ? RuleOutcome.completed : RuleOutcome.failed,
      failure: why,
    );
    if (!done.isCompleted) done.complete(why);
    try {
      links.onRun?.call(LinkRun(link, data, why));
    } on Object catch (e, st) {
      // The host's to hear: the runs waiting go on.
      links._err(e, st);
    }
    _running = false;
    if (_queue.isNotEmpty && !_stopped) _queue.removeAt(0).$1();
  }

  Future<String?> _steps(
    Object? data,
    String? parent,
    String? conversation,
    Map<String, int> revisions,
  ) async {
    final cause = parent == null
        ? null
        : Cause(_p.who, parent: parent, conversation: conversation);
    final calls = link.steps.length;
    for (final (i, s) in link.steps.indexed) {
      if (_stopped) return 'stopped';
      switch (s) {
        case WaitStep(:final duration):
          // Stopping ends the wait: a run is not held for its whole
          // length by a link that is gone.
          final waited = Completer<void>();
          final timer = Timer(duration, waited.complete);
          _timers.add(timer);
          await _untilStopped(waited.future);
          timer.cancel();
          _timers.remove(timer);
          if (_stopped) return 'stopped';
        case CallStep(:final command, :final params, :final orContinue):
          // Stopping ends the wait for an answer too: the call goes on
          // as the registry has it, the run does not.
          if (revisions.entries.any(
            (e) => _p.accessRevision(e.key) != e.value,
          )) {
            return 'access changed';
          }
          if (rule != null && !_conditionsHold()) {
            return 'state condition failed';
          }
          final action = rule?._actions[rule?._delay == null ? i : i - 1];
          final callId = links._trackCall(conversation);
          final r = await _untilStopped(
            action == null
                ? _p.call(
                    command,
                    _resolve(params, data),
                    cause: cause,
                    id: callId,
                  )
                : _p.callAs(
                    command,
                    action.params(data),
                    action.shape,
                    id: callId,
                    cause: cause,
                  ),
          );
          if (r == null || _stopped) return 'stopped';
          if (r is CallDone || orContinue) continue;
          final whyNot = r.why ?? '$r';
          return calls == 1
              ? whyNot
              : 'step ${i + 1} of $calls ($command)'
                    '${i == 0 ? '' : ', after ${i == 1 ? 'step 1' : 'steps 1-$i'} done'}'
                    ': $whyNot';
      }
    }
    return null;
  }

  /// [v] with each `$trigger.<path>` the value at that path in [data].
  static Object? _resolveValue(Object? v, Object? data) => switch (v) {
    final String s when s == r'$trigger' => data,
    final String s when s.startsWith(r'$trigger.') => jsonAt(
      data,
      s.substring(9),
    ),
    final Map<Object?, Object?> m => {
      for (final e in m.entries) '${e.key}': _resolveValue(e.value, data),
    },
    final List<Object?> l => [for (final x in l) _resolveValue(x, data)],
    _ => v,
  };

  static Map<String, Object?> _resolve(
    Map<String, Object?> params,
    Object? data,
  ) => {for (final e in params.entries) e.key: ?_resolveValue(e.value, data)};

  void stop() {
    _stopped = true;
    _pending?.cancel();
    _halt?.complete();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    for (final t in [..._timers]) {
      t.cancel();
    }
    // What waited its turn is told it will not run: a press waiting on it
    // (a command's call) ends, rather than hold the call to its deadline.
    for (final (_, done) in _queue) {
      if (!done.isCompleted) done.complete('stopped');
    }
    _queue.clear();
  }
}
