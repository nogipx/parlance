part of 'registry.dart';

/// One change kept for a reader that may reconnect within the replay window.
final class _PolicyChange {
  _PolicyChange(
    this.word,
    this.seq,
    this.revision, {
    this.who,
    this.granted = false,
    Callers? before,
    Callers? next,
  }) : before = before == null ? null : Callers(Map.unmodifiable(before.rules)),
       next = next == null ? null : Callers(Map.unmodifiable(next.rules));

  final String word;
  final int seq, revision;
  final Principal? who;
  final bool granted;
  final Callers? before, next;

  bool grants(Principal reader) => who != null
      ? granted && who == reader.whole
      : before?.allows(reader) == false && next?.allows(reader) != false;

  late final int bytes =
      96 +
      2 * word.length +
      2 * (who?.selector.length ?? 0) +
      (before == null ? 0 : jsonWeight(before!.toJson())) +
      (next == null ? 0 : jsonWeight(next!.toJson()));
}

/// Revisions for values queued by live participants of the same principal.
final class _ReaderRevisions {
  _ReaderRevisions(this.base);
  final int base;
  int users = 1;
  final Map<String, int> words = {};

  int revisionOf(String word, int publisher) {
    final scoped = words[word] ?? base;
    return scoped > publisher ? scoped : publisher;
  }
}

/// The declaration stays with its handles; the host's policy is stored separately.
extension on Registry {
  _ReaderRevisions _recoverRevisions(Principal who) {
    final reader = _ReaderRevisions(_forgottenRevision);
    for (final change in _policyHistory) {
      if (change.who == who && _declared(change.word) != null) {
        reader.words[change.word] = change.revision;
      }
    }
    return reader;
  }

  Descriptor? _declared(String word) {
    final n = word;
    return _states[n]?.descriptor ??
        _commands[n]?.descriptor ??
        _facts[n]?.descriptor ??
        _streams[n]?.descriptor;
  }

  bool _invoked(Descriptor d) =>
      d is CallableDescriptor || (d is DataStreamDescriptor && d.input != null);

  Callers? _policy(Descriptor d) {
    final override = _wordAccess[d.name];
    if (_invoked(d)) {
      return override?.callers ??
          switch (d) {
            CallableDescriptor() => d.callers,
            DataStreamDescriptor() => d.readers,
            _ => null,
          };
    }
    return override?.readers ??
        switch (d) {
          StateDescriptor() => d.readers,
          FactDescriptor() => d.readers,
          DataStreamDescriptor() => d.readers,
          _ => null,
        };
  }

  bool _ownPublication(Principal who, String word) {
    // A bare kind and an instance of that kind are distinct publication targets.
    final target = who.selector;
    return word.lastIndexOf('/') == target.length && word.startsWith(target);
  }

  bool _participantAllows(
    Principal by,
    String word,
    WordRole? role, {
    WordRole? asRole,
  }) {
    if (_participantAccess.isEmpty) return true;
    final whole = by.whole;
    final allowed = _participantAccess[whole];
    if (allowed == null) return true;
    if (_ownPublication(whole, word)) return true;
    return role != null &&
        allowed[word] == role &&
        (asRole == null || role == asRole);
  }

  Access _accessFor(String word, Principal by, {WordRole? asRole}) {
    final d = _declared(word);
    if (!_participantAllows(by, word, d?.role, asRole: asRole)) {
      return Access.deny;
    }
    return d == null ? Access.allow : _policy(d)?.accessOf(by) ?? Access.allow;
  }

  void _rememberPolicy(_PolicyChange change) {
    final before = change.before;
    if (before != null &&
        before.rules.containsKey('*') &&
        before.rules.values.every((rule) => rule != Access.deny)) {
      return; // Everybody already had read access.
    }
    _policyHistory.add(change);
    _policyBytes += change.bytes;
    _trimPolicyHistory();
    if (change.granted || change.before != null) _grants.add(change);
  }

  void _trimPolicyHistory() {
    final oldestCursor = _retained.isEmpty ? seq : _retained.first.from - 1;
    while (_policyHistory.isNotEmpty &&
        (_policyHistory.first.seq < oldestCursor ||
            _policyHistory.length > limits.retainTicks ||
            _policyBytes > limits.retainBytes)) {
      final gone = _policyHistory.removeFirst();
      _policyBytes -= gone.bytes;
      if (gone.granted || gone.before != null) _forgottenPolicySeq = gone.seq;
      _forgottenRevision = gone.revision;
    }
  }

  void _withdrawReadAccess(Descriptor d) {
    final readers = _policy(d);
    if (readers != null) {
      _rememberPolicy(
        _PolicyChange(d.name, seq, _policySerial, before: readers),
      );
    }
    for (final who in _participantAccess.keys) {
      if (!_participantAllows(who, d.name, d.role)) {
        _rememberPolicy(
          _PolicyChange(d.name, seq, _policySerial, who: who, granted: true),
        );
      }
    }
  }

  D _effective<D extends Descriptor>(D d, {Principal? by}) {
    final denied = by != null && !_participantAllows(by, d.name, d.role);
    if (!denied && !_wordAccess.containsKey(d.name)) return d;
    final field = d is QueryDescriptor
        ? 'askers'
        : _invoked(d)
        ? 'callers'
        : 'readers';
    final json = {...d.toJson()};
    final policy = denied ? const Callers({}) : _policy(d);
    if (policy == null) {
      json.remove(field);
    } else {
      json[field] = policy.toJson();
    }
    return Descriptor.fromJson(json) as D;
  }

  D? _effectiveOrNull<D extends Descriptor>(D? d) =>
      d == null ? null : _effective(d);

  void _checkAccess(Descriptor d) {
    final access = _wordAccess[d.name];
    if (access == null) return;
    if ((_invoked(d) ? access.readers : access.callers) != null) {
      throw ArgumentError('wrong access field for ${d.name}');
    }
  }

  void _setAccess(WordAddress address, WordAccess? access) {
    refuseInQuery('change access to $address');
    if (_disposing) throw StateError('the host ended');
    final word = address.toString();
    Callers? copy(Callers? p) {
      if (p == null) return null;
      p.check();
      return Callers(Map.unmodifiable(p.rules));
    }

    final next = access == null
        ? null
        : WordAccess(
            readers: copy(access.readers),
            callers: copy(access.callers),
          );
    final before = _wordAccess[word];
    final data = _facts[word]?.descriptor ?? _states[word]?.descriptor;
    final readersBefore = data == null ? null : _policy(data);
    if (next == null || (next.readers == null && next.callers == null)) {
      _wordAccess.remove(word);
    } else {
      _wordAccess[word] = next;
    }
    try {
      if (_declared(word) case final d?) _checkAccess(d);
    } on Object {
      if (before == null) {
        _wordAccess.remove(word);
      } else {
        _wordAccess[word] = before;
      }
      rethrow;
    }
    Map<String, Object?> json(WordAccess? a) => {
      'readers': a?.readers?.toJson(),
      'callers': a?.callers?.toJson(),
    };
    if (jsonEquals(json(before), json(_wordAccess[word]))) return;
    final revision = ++_policySerial;
    if (_declared(word) != null || _wordAccess.containsKey(word)) {
      _accessRevisions[word] = revision;
    } else {
      _accessRevisions.remove(word);
    }
    if (data != null && readersBefore != null) {
      _rememberPolicy(
        _PolicyChange(
          word,
          seq,
          revision,
          before: readersBefore,
          next: _policy(data),
        ),
      );
    }
    _accessChanged({word});
  }

  void _setParticipantAccess(
    Principal who,
    Map<WordAddress, WordRole>? allowed,
  ) {
    refuseInQuery('change access for $who');
    if (_disposing) throw StateError('the host ended');
    who.check();
    if (who.owner.isNotEmpty) {
      throw ArgumentError.value(who, 'who', 'use its whole principal');
    }
    final before = _participantAccess[who];
    if (before == null && allowed == null) return;
    final next = allowed == null
        ? null
        : {for (final e in allowed.entries) e.key.toString(): e.value};
    final changed = <String>{};
    for (final d in catalog) {
      if ((before == null || before[d.name] == d.role) ==
          (next == null || next[d.name] == d.role)) {
        continue;
      }
      if (_ownPublication(who, d.name)) continue;
      changed.add(d.name);
    }
    if (next == null) {
      _participantAccess.remove(who);
    } else {
      _participantAccess[who] = next;
    }
    if (changed.isEmpty) return;
    final revision = ++_policySerial;
    for (final word in changed) {
      _activeReaders[who]?.words[word] = revision;
      final data = _facts[word]?.descriptor ?? _states[word]?.descriptor;
      _rememberPolicy(
        _PolicyChange(
          word,
          seq,
          revision,
          who: who,
          granted: data != null && (next == null || next[word] == data.role),
        ),
      );
    }
    _accessChanged(changed, participant: who);
  }

  void _accessChanged(Set<String> words, {Principal? participant}) {
    // Revocation closes streams synchronously before any more values are admitted.
    for (final observation in _activeStreams.values.toList()) {
      final word = observation.word;
      if (words.contains(word) &&
          (participant == null || observation.cause.by.whole == participant) &&
          _accessFor(word, observation.cause.by) == Access.deny) {
        _streamLeases[observation.id]?.end(
          StreamFailure(
            StreamFailureCode.notPermitted,
            '${observation.cause.by} may not use $word',
          ),
        );
      }
    }
    _accessChanges.add((who: participant, words: Set.unmodifiable(words)));
    for (final word in words) {
      _announce(AccessChanged(word, participant: participant));
    }
  }

  Map<String, Object?> _accessEvidence(String word, Principal by) {
    final d = _declared(word);
    final policy = d == null ? null : _policy(d);
    String? selector;
    for (Principal? p = by; p != null; p = p.parent) {
      if (policy?.rules.containsKey(p.selector) ?? false) {
        selector = p.selector;
        break;
      }
    }
    selector ??= policy?.rules.containsKey('*') == true ? '*' : null;
    return {
      'revision': accessRevision(word, by: by),
      'access': _accessFor(word, by).name,
      'selector': selector,
      'source': !_participantAllows(by, word, d?.role)
          ? 'participant'
          : _wordAccess.containsKey(word)
          ? 'host'
          : 'declaration',
    };
  }

  void _warnAccess(
    String word,
    Principal by,
    AccessOperation operation, {
    String? id,
    Cause? cause,
  }) {
    if (operation == AccessOperation.read && isSubscriptionRead) return;
    if (_accessFor(word, by) != Access.warn) return;
    _notice(
      word,
      'access.warn',
      cause: cause ?? Cause(by),
      data: {
        'operation': operation.name,
        'call': id,
        ..._accessEvidence(word, by),
      },
    );
    final warning = AccessWarning(
      word: word,
      by: by,
      operation: operation,
      at: clock.now(),
      id: id,
      cause: cause,
    );
    if (!_accessWarnings.isClosed) _accessWarnings.add(warning);
    if (_accessLog.isEnabled(RpcLogLevel.warning)) {
      _accessLog.warning('unexpected access', data: warning.toJson());
    } else if (!_traced) {
      assert(() {
        developer.log(
          'unexpected access: ${warning.toJson()}',
          name: 'parlance.access',
          level: 900,
        );
        return true;
      }());
    }
  }
}
