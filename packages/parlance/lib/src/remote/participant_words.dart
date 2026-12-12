part of 'participant.dart';

abstract interface class _CheckedWord {
  Descriptor get d;
  WhyNot? get whyNot;
  Principal? get as;
  String? get why;
  set why(String? value);
  bool get told;
  set told(bool value);
}

// A replacement can reuse both the id and callback of a retired guard.
final class _Guard {
  _Guard(this.id, this.check, this.as);
  final String id;
  final GuardCheck check;
  final Principal? as;
}

final class _Command implements _CheckedWord {
  _Command(this.d, this.handler, this.whyNot, this.as);

  /// A command's or a query's.
  @override
  final CallableDescriptor d;
  final CommandHandler handler;
  @override
  final WhyNot? whyNot;

  /// The owner that defined it; null for the participant itself.
  @override
  final Principal? as;

  /// What its check said last, told to the host.
  @override
  String? why;
  @override
  bool told = false;
}

final class _State implements IStateHandle {
  _State(this._participant, this.descriptor, this._by);
  final RemoteParticipant _participant;

  /// The owner that defined it; null for the participant itself.
  final Principal? _by;

  @override
  final StateDescriptor descriptor;

  /// It goes across as JSON.
  @override
  Shape<Object?>? get shape => null;

  @override
  void set(Object? value, {String? key, Cause? cause}) {
    // What a participant gone writes is not written, nor what an owner
    // withdrawn writes of a word it no longer has: code still running when
    // it went is let go quietly, as in the host's process.
    if (_gone) return;
    final c = _participant._as(cause, _by);
    _checkKey(key);
    // Refused here, as in the host's process, not later in errors.
    final v = freezeJson(descriptor.type.check(value));
    _participant._ask({
      'op': 'set',
      'state': descriptor.name,
      'key': ?key,
      'value': v,
      ...RemoteParticipant._causeOf(c),
      ...RemoteParticipant._asOf(_by),
    });
    _participant._changing(descriptor.name, key);
    (_participant._ownStates[descriptor.name] ??= {})[key] = v;
  }

  /// Whether it writes no more: its participant went, or it was withdrawn
  /// (disposed, or its owner was).
  bool get _gone =>
      _participant._disposed ||
      !identical(_participant._states[descriptor.name], this);

  @override
  void remove({String? key, Cause? cause}) {
    if (_gone) return;
    final c = _participant._as(cause, _by);
    _checkKey(key);
    _participant._ask({
      'op': 'remove',
      'state': descriptor.name,
      'key': ?key,
      ...RemoteParticipant._causeOf(c),
      ...RemoteParticipant._asOf(_by),
    });
    _participant._changing(descriptor.name, key);
    _participant._ownStates[descriptor.name]?.remove(key);
  }

  void _checkKey(String? key) {
    if (descriptor.keyed && (key == null || key.isEmpty)) {
      throw ArgumentError(
        '${descriptor.name} is keyed by ${descriptor.key}: give a key',
      );
    }
    if (!descriptor.keyed && key != null) {
      throw ArgumentError('${descriptor.name} has no keys');
    }
  }

  @override
  void dispose() {
    if (_gone) return;
    _participant._states.remove(descriptor.name);
    if (_participant._ownStates.remove(descriptor.name) == null) return;
    _participant._ask({'op': 'undefine', 'name': descriptor.name});
  }
}

final class _Fact implements IFactHandle {
  _Fact(this._participant, this.descriptor, {Principal? as}) : _by = as;
  final RemoteParticipant _participant;

  /// The owner that says it; null for the participant itself.
  final Principal? _by;

  @override
  final FactDescriptor descriptor;

  /// It goes across as JSON.
  @override
  Shape<Object?>? get shape => null;

  /// Says [payload]. True: whether the registry took it (a repeat of [id]
  /// is dropped there) is not known when it is said.
  @override
  bool say(Object? payload, {String? id, Cause? cause}) {
    // Gone, or withdrawn with its owner: said nowhere, as in the host's
    // process.
    if (_gone) return false;
    final speaker = _by ?? _participant.who;
    cause ??= inReplyAs(speaker);
    final by = cause != null && !_participant._ownAct(cause.by, speaker)
        ? cause.by
        : null;
    _participant._ask({
      'op': 'emit',
      'fact': descriptor.name,
      'payload': freezeJson(descriptor.type.check(payload)),
      // Its id is given here, so a fact sent again after a drop is dropped
      // by the host if it took it before.
      'id': id ?? newId(),
      'by': ?by?.toJson(),
      ...RemoteParticipant._causeOf(cause),
      ...RemoteParticipant._asOf(_by),
    });
    return true;
  }

  bool get _gone =>
      _participant._disposed ||
      !identical(_participant._facts[descriptor.name], this);

  @override
  void dispose() {
    if (_gone) return;
    _participant._facts.remove(descriptor.name);
    _participant._ask({'op': 'undefine', 'name': descriptor.name});
  }
}

final class _Served extends ParlanceOwnerContractPeer {
  _Served(super.endpoint, this._participant);
  final RemoteParticipant _participant;

  @override
  Stream<WireJson> onOpenData(WireJson request, {RpcContext? context}) =>
      encodeDataStream(() => _participant._serveData(request.json));

  @override
  Future<WireJson> onUploadData(
    Stream<WireJson> requests, {
    RpcContext? context,
  }) => encodeDataStream(
    () => _participant._receiveOwnerData(requests, 'clientStream', context),
  ).single;

  @override
  Stream<WireJson> onExchangeData(
    Stream<WireJson> requests, {
    RpcContext? context,
  }) => encodeDataStream(
    () => _participant._receiveOwnerData(requests, 'bidiStream', context),
  );

  @override
  Future<WireServed> onServe(WireServe request, {RpcContext? context}) =>
      _participant._serve(request);

  @override
  Future<WireJson> onJudge(WireJson request, {RpcContext? context}) async =>
      _participant._judge(request.json);

  @override
  Future<RpcNull> onExpire(WireName request, {RpcContext? context}) async {
    _participant._expire(request.name);
    return const RpcNull();
  }
}
