part of 'registry.dart';

// Each store is ordered by insertion. The oldest global entry is therefore
// also the head of its store. Identity keys avoid comparing user payloads.
extension _Retention on Registry {
  bool _fitsHistory(int bytes) {
    final cap = limits.historyBytes;
    return cap == null || bytes <= cap;
  }

  void _track(Object entry, int bytes) {
    _history[entry] = bytes;
    _historyBytes += bytes;
  }

  int _release(Object entry) {
    final bytes = _history.remove(entry)!;
    _historyBytes -= bytes;
    return bytes;
  }

  void _trimHistory() {
    final cap = limits.historyBytes;
    if (cap == null) return;
    while (_history.isNotEmpty && _historyBytes > cap) {
      switch (_history.keys.first) {
        case Tick():
          _dropTick();
        case FactMessage(:final fact):
          _dropFact(fact);
        case CallRecord(:final id):
          _dropCall(id);
        case JournalDiagnostic():
          _dropDiagnostic();
        case _PolicyChange():
          _dropPolicy();
        default:
          throw StateError('Unknown history entry');
      }
    }
  }

  void _dropTick() {
    final dropped = _retained.removeFirst();
    _release(dropped.tick);
    _retainedBytes -= dropped.bytes;
    for (final change in dropped.tick.changes) {
      _forgottenChanges.add((state: change.state, key: change.key));
    }
  }

  void _dropFact(String name) {
    final recent = _recent[name]!;
    final dropped = recent.removeFirst();
    _release(dropped);
    if (recent.length == 0) _recent.remove(name);
    if (identical(_recentById[dropped.id], dropped)) {
      _recentById.remove(dropped.id);
    }
  }

  void _dropCall(String id) {
    _recentCallBytes -= _release(_recentCalls.remove(id)!) - 64;
  }

  void _dropDiagnostic() {
    _diagnosticBytes -= _release(_diagnostics.removeFirst());
  }

  void _dropPolicy() {
    final gone = _policyHistory.removeFirst();
    _policyBytes -= _release(gone);
    if (gone.granted || gone.before != null) _forgottenPolicySeq = gone.seq;
    _forgottenRevision = gone.revision;
  }
}

extension _RetryBudget on Registry {
  void _forgetRetry(String id) {
    _completedRetries.remove(id);
    _dedupBytes -= _calls.remove(id)!.bytes;
  }

  // Keep the ID until normal expiry. Memory pressure must not cause another
  // execution of a payment or other side effect.
  void _discardReply(String id, _SeenCall seen) {
    _completedRetries.remove(id);
    _dedupBytes -= seen.bytes;
    seen.bytes = 0;
    seen.params = null;
    seen.result = Future.value(
      const CallRefused(
        Refusal.unavailable,
        'Retry payload evicted. The operation may already have completed.',
      ),
    );
  }

  bool _makeRetryRoom(int bytes) {
    final cap = limits.dedupBytes;
    if (cap == null) return true;
    if (bytes > cap) return false;
    while (_dedupBytes + bytes > cap && _completedRetries.isNotEmpty) {
      final id = _completedRetries.first;
      _discardReply(id, _calls[id]!);
    }
    return _dedupBytes + bytes <= cap;
  }

  void _watchRetry(
    String id,
    _SeenCall seen,
    Future<CallResult<Object?>> result, {
    bool late = false,
  }) {
    bool current() =>
        identical(_calls[id], seen) && identical(seen.result, result);
    unawaited(
      result.then<void>(
        (reply) {
          if (!current()) return;
          if (!late && reply is CallCancelled) {
            _forgetRetry(id);
            return;
          }
          final bytes = resultWeight(reply);
          final cap = limits.dedupBytes;
          if ((cap != null && seen.bytes + bytes > cap) ||
              !_makeRetryRoom(bytes)) {
            _discardReply(id, seen);
            return;
          }
          seen.bytes += bytes;
          _dedupBytes += bytes;
          _completedRetries.add(id);
        },
        onError: (Object error, StackTrace stack) {
          if (current()) _discardReply(id, seen);
        },
      ),
    );
  }
}
