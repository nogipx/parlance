part of 'registry.dart';

// The handler can keep running after its caller stops waiting.
typedef _RunningHandler = ({
  _CommandEntry entry,
  CancellationToken expired,
  LogSpanHandle span,
  Future<Object?> work,
});

/// One attempt owns its pending and running entries. A retry can reuse the
/// same ID, so only remove entries that still belong to this attempt.
final class _Invocation {
  _Invocation(
    this.registry,
    this.id,
    this.command,
    this.params,
    this.cause, {
    required this.record,
    this.retry,
  }) : started = registry.clock.now(),
       ambiguous =
           registry._recentCalls.containsKey(id) ||
           registry._running.containsKey(id) ||
           registry._pendingCalls.containsKey(id);

  // A handler can return any value, including null.
  static final _cancelledMark = Object();

  final Registry registry;
  final _SeenCall? retry;
  final String id;
  final String command;
  final Cause cause;
  final bool record;
  final DateTime started;
  final bool ambiguous;

  Kept params;
  JournalDiagnostic? _pending;
  CallStarted? _running;

  Future<CallResult<Object?>> run(CancellationToken? cancel) async {
    try {
      if (record) {
        _waiting('attempt', {
          'accessRevision': registry.accessRevision(command, by: cause.by),
        });
      }
      final entry = registry._commands[command];
      if (entry == null) {
        return _finish(
          CallRefused(Refusal.unknownCommand, 'no command $command'),
        );
      }
      if (_admit(entry) case final refusal?) return _finish(refusal);

      // Keep local guards synchronous. An unconditional await here changes
      // when the handler starts relative to other calls in the same turn.
      final pending = PendingCall._kept(id, entry.descriptor, params, cause);
      var waited = false;
      for (final guard in [...registry._guards.values]) {
        String? denial;
        switch (guard) {
          case _LocalGuard():
            denial = _checkLocal(guard, pending);
          case _AskedGuard():
            if (guard.judges?.call(command) == false) continue;
            waited = true;
            if (record) _waiting('guard.waiting', {'guard': guard.id});
            try {
              denial = await untilCancelled(
                guard.ask(pending).timeout(guard.timeout),
                cancel,
                () => null,
              );
              if (cancel?.isCancelled ?? false) {
                return _finish(const CallCancelled());
              }
            } on Object catch (error) {
              denial = _guardFailure(guard, error);
            }
        }
        if (record) {
          registry._decision(id, command, cause, 'guard.decided', {
            'guard': guard.id,
            'allowed': denial == null,
            if (denial != null) 'why': _summary(denial),
          });
        }
        if (denial != null) {
          return _finish(CallRefused(Refusal.denied, denial, guard: guard.id));
        }
      }

      if (_recheck(entry, waited: waited) case final refusal?) {
        return _finish(refusal);
      }
      if (cancel?.isCancelled ?? false) return _finish(const CallCancelled());

      final handler = _start(entry);
      CallResult<Object?> result;
      try {
        final first = await untilCancelled<Object?>(
          handler.work,
          cancel,
          () => _cancelledMark,
        ).timeout(entry.descriptor.deadline);
        result = identical(first, _cancelledMark)
            ? _stopWaiting(handler, const CallCancelled(), 'cancelled')
            : _answer(entry, first);
      } on TimeoutException {
        result = _stopWaiting(handler, const CallTimedOut(), 'timed out');
      } catch (error, stack) {
        result = _failed(error, stack);
      }
      if (result is! CallTimedOut && result is! CallCancelled) {
        _closeHandler(handler, result);
      }
      return _finish(result);
    } finally {
      _clearPending();
    }
  }

  CallRefused? _admit(_CommandEntry entry) {
    try {
      params = registry._admitParams(entry.params, params);
    } on TypeMismatch catch (error) {
      return CallRefused(Refusal.invalidParams, '$error');
    }
    if (_checkAccess() case final refusal?) return refusal;
    if (record) {
      registry._decision(
        id,
        command,
        cause,
        'access.allowed',
        registry._accessEvidence(command, cause.by),
      );
    }
    registry._warnAccess(
      command,
      cause.by,
      entry.query ? AccessOperation.query : AccessOperation.call,
      id: id,
      cause: cause,
    );
    return _availability(entry);
  }

  CallRefused? _checkAccess() {
    if (registry._accessFor(command, cause.by) != Access.deny) return null;
    return CallRefused(
      Refusal.notPermitted,
      '${cause.by} may not call $command',
    );
  }

  CallRefused? _availability(_CommandEntry entry) {
    final reason = entry.whyNot?.call();
    return reason == null ? null : CallRefused(Refusal.unavailable, reason);
  }

  CallRefused? _recheck(_CommandEntry entry, {required bool waited}) {
    if (registry._commands[command] != entry) {
      return CallRefused(Refusal.unknownCommand, '$command is gone');
    }
    if (_checkAccess() case final refusal?) return refusal;
    return waited ? _availability(entry) : null;
  }

  String? _checkLocal(_LocalGuard guard, PendingCall pending) {
    try {
      return guard.check(pending);
    } catch (error, stack) {
      final reason = 'its guard ${guard.id} failed: $error';
      registry._onError(error, stack);
      return reason;
    }
  }

  String _guardFailure(_AskedGuard guard, Object error) {
    final log = registry._callLog;
    if (log.isEnabled(RpcLogLevel.warning)) {
      log.warning(
        'guard could not be asked',
        error: error,
        data: {'guard': guard.id, 'command': command, 'id': id},
      );
    }
    return 'its guard ${guard.id} could not be asked: $error';
  }

  void _waiting(String event, Map<String, Object?> data) {
    final pending = registry._waiting(id, command, cause, event, data);
    _pending = pending;
    registry._pendingCalls[id] = pending;
  }

  void _clearPending() {
    if (identical(registry._pendingCalls[id], _pending)) {
      registry._pendingCalls.remove(id);
    }
  }

  _RunningHandler _start(_CommandEntry entry) {
    final expired = CancellationToken();
    final span = registry._trace.open(
      id,
      command,
      params,
      cause,
      query: entry.query,
    );
    final returns = entry.returns;
    final call = CommandCall._kept(
      id,
      command,
      params,
      cause,
      expired,
      returns is JsonValue ? null : returns,
      span: span,
    );
    if (record) {
      _clearPending();
      final running = keptStarted(
        id: id,
        command: command,
        params: params,
        cause: cause,
        started: started,
        ambiguous: ambiguous,
      );
      _running = running;
      registry._running[id] = running;
      if (!registry._starts.isClosed) registry._starts.add(running);
      registry._journal.started(running);
    }
    final work = Future<Object?>.sync(
      () => entry.query
          ? asQuery(command, () => entry.local.call(call))
          : entry.local.call(call),
    );
    return (entry: entry, expired: expired, span: span, work: work);
  }

  CallResult<Object?> _answer(_CommandEntry entry, Object? answer) {
    final shape = entry.returns;
    if (shape == null) return const CallDone(null);
    try {
      return keptDone(
        Kept(shape.check(answer), shape is JsonValue ? null : shape),
      );
    } on TypeMismatch catch (error) {
      return CallFailed('returned a wrong value: $error');
    }
  }

  CallResult<Object?> _failed(Object error, StackTrace stack) =>
      error is AnswerLost ? CallLost(id, error.how) : CallFailed(error, stack);

  /// Reply now. Retries wait for the handler's actual result.
  CallResult<Object?> _stopWaiting(
    _RunningHandler handler,
    CallResult<Object?> reply,
    String event,
  ) {
    final earlyReply = (result: reply, at: registry.clock.now());
    handler.expired.cancel();
    handler.span.event(event, level: RpcLogLevel.warning);
    final lateResult = handler.work.then(
      (value) => _answer(handler.entry, value),
      onError: _failed,
    );
    unawaited(
      lateResult.then((result) {
        _closeHandler(handler, result, late: true);
        _finish(result, earlyReply: earlyReply);
      }),
    );
    if (retry case final seen? when identical(registry._calls[id], seen)) {
      seen.result = lateResult;
      registry._watchRetry(id, seen, lateResult, late: true);
    }
    return reply;
  }

  void _closeHandler(
    _RunningHandler handler,
    CallResult<Object?> result, {
    bool late = false,
  }) {
    if (identical(registry._running[id], _running)) {
      registry._running.remove(id);
    }
    registry._trace.close(
      id,
      handler.span,
      result,
      late: late,
      query: handler.entry.query,
    );
  }

  CallResult<Object?> _finish(
    CallResult<Object?> result, {
    ({CallResult<Object?> result, DateTime at})? earlyReply,
  }) {
    _clearPending();
    if (result is CallDone<Object?>) {
      registry._builtAgainst.answered(command, cause.by, result);
    }
    if (result is CallRefused) _reportRefusal(result);
    if (record && !registry._disposing && !registry._records.isClosed) {
      final current = registry._running[id];
      registry._remember(
        keptRecord(
          id: id,
          command: command,
          params: params,
          cause: cause,
          result: result,
          started: started,
          ambiguous:
              ambiguous ||
              (registry._recentCalls[id]?.ambiguous ?? false) ||
              (current != null && !identical(current, _running)),
          finished: registry.clock.now(),
          late: earlyReply != null,
          replyResult: earlyReply?.result,
          repliedAt: earlyReply?.at,
        ),
      );
    }
    return result;
  }

  static String _summary(String reason) =>
      reason.length > 1024 ? reason.substring(0, 1024) : reason;

  void _reportRefusal(CallRefused refusal) {
    final CallRefused(:code, why: reason, :guard) = refusal;
    if (record) {
      registry._decision(id, command, cause, 'refused', {
        'code': code.name,
        'why': _summary(reason),
        'guard': guard,
        'accessRevision': registry.accessRevision(command, by: cause.by),
        if (code == Refusal.notPermitted)
          ...registry._accessEvidence(command, cause.by),
      });
    }
    final log = registry._callLog;
    if (!log.isEnabled(RpcLogLevel.info)) return;
    final origin = cause.originOf(command);
    log.info(
      'refused',
      data: {
        'command': command,
        'code': code.name,
        'id': id,
        'conversation': cause.conversationOf(id),
        'by': cause.by.selector,
        'origin': origin.word,
        'originBy': origin.by.selector,
        'reason': reason,
        'guard': ?guard,
      },
    );
  }
}
