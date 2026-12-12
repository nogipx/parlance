part of 'participant.dart';

/// A remote participant for one of its owners (SPEC §22.3): the
/// participant's own machinery, each thing it asks told as that owner's
/// (`as`).
final class _OfOwner implements IRawParticipant {
  _OfOwner(this._root, this.who);
  final RemoteParticipant _root;

  bool get _active => !_root._disposed && identical(_root._ofOwners[who], this);

  RemoteParticipant get _liveRoot {
    if (!_active) throw StateError('participant $who is gone');
    return _root;
  }

  @override
  final Principal who;

  @override
  IRawParticipant get whole => _liveRoot;

  @override
  Set<String> get vocabularyNames => _root.vocabularyNames;

  @override
  WordAccess get access => _root.access;

  @override
  Clock get clock => _root.clock;

  @override
  Object? read(String state, {String? key}) => _root.read(state, key: key);

  @override
  T? readAs<T>(String state, Shape<T> shape, {String? key}) =>
      _root.readAs(state, shape, key: key);

  @override
  Map<String?, Object?> readAll(String state) => _root.readAll(state);

  @override
  Map<String?, T> readAllAs<T>(String state, Shape<T> shape) =>
      _root.readAllAs(state, shape);

  @override
  Future<Map<String?, Object?>> fetch(String state, {bool keep = true}) =>
      _root.fetch(state, keep: keep);

  @override
  Future<Map<String, Object?>> describe() => _root.describe();

  @override
  Future<Explanation> explain(
    String state, {
    String? key,
    int historyCount = 0,
  }) => _root.explain(state, key: key, historyCount: historyCount);

  @override
  Future<Map<String, Object?>> inspectCall(String id) => _root.inspectCall(id);

  @override
  int accessRevision(String word) => _root.accessRevision(word);

  @override
  Stream<void> get catalogChanges => _root.catalogChanges;

  @override
  Stream<StateEvent<T>> watchEvents<T>(
    String state,
    Shape<T> shape, {
    String? key,
  }) => _root.watchEvents(state, shape, key: key);

  @override
  Stream<Object?> watch(String state, {String? key}) =>
      _root.watch(state, key: key);

  @override
  Stream<T?> watchAs<T>(String state, Shape<T> shape, {String? key}) =>
      _root.watchAs(state, shape, key: key);

  @override
  Stream<void> changes(Set<String> states) => _root.changes(states);

  @override
  Stream<FactMessage> facts(String fact) => _root.facts(fact);

  @override
  Stream<(T, FactMessage)> factsAs<T>(String fact, Shape<T> shape) =>
      _root.factsAs(fact, shape);

  @override
  Future<List<FactMessage>> recent(String fact, int count) =>
      _root.recent(fact, count);

  @override
  Future<CallResult<Object?>> call(
    String command,
    Map<String, Object?> params, {
    String? id,
    Cause? cause,
    CancellationToken? cancel,
  }) => _root._call(
    command,
    params,
    id: id,
    cause: cause,
    owner: this,
    cancel: cancel,
  );

  @override
  Future<CallResult<Object?>> callAs(
    String command,
    Object? params,
    Shape<Object?> shape, {
    String? id,
    Cause? cause,
    CancellationToken? cancel,
  }) => call(
    command,
    shape.toJson(params)! as Map<String, Object?>,
    id: id,
    cause: cause,
    cancel: cancel,
  );

  @override
  bool get synced => _root.synced;

  @override
  WordStatus status(String word) => _root.status(word);

  @override
  Stream<WordStatus> statusChanges(String word) => _root.statusChanges(word);

  @override
  Descriptor? descriptor(String word) => _root.descriptor(word);

  @override
  void builtAgainst(Iterable<IWord> words, {String? from, Principal? target}) {
    if (!_active) return;
    if (target != null) {
      GeneratedWords(
        participant: this,
        target: target,
      ).builtAgainst(words, from: from);
      return;
    }
    _root._builtAgainst(schemasOf(words), from, who);
    _root._watchBuilt(words, from);
  }

  @override
  IStateHandle defineState(StateDescriptor d, {Shape<Object?>? shape}) =>
      _liveRoot._defineState(d, who);

  @override
  IHandle defineCommand(
    CommandDescriptor d,
    CommandHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? returns,
  }) => _liveRoot._defineCommand(d, handler, whyNot, who);

  @override
  IHandle defineQuery(
    QueryDescriptor d,
    CommandHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? returns,
  }) => _liveRoot._defineCommand(d, handler, whyNot, who);

  @override
  Stream<T> openStream<T>(
    String name,
    Object? params,
    Shape<Object?> paramsShape,
    Shape<T> itemShape, {
    CancellationToken? cancel,
    Stream<Object?>? input,
    Shape<Object?>? inputShape,
    String kind = 'serverStream',
  }) => _root._openData(
    name,
    params,
    paramsShape,
    itemShape,
    cancel: cancel,
    input: input,
    inputShape: inputShape,
    kind: kind,
    owner: this,
  );

  @override
  IHandle defineStream(
    DataStreamDescriptor d,
    StreamHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? item,
    Shape<Object?>? input,
  }) => _liveRoot._defineStream(d, handler, whyNot, who);

  @override
  IFactHandle defineFact(FactDescriptor d, {Shape<Object?>? shape}) =>
      _liveRoot._defineFact(d, who);

  @override
  IHandle addGuard(String id, GuardCheck check) =>
      _liveRoot._addGuard(id, check, who);

  @override
  void whyNotChanged(String command) => _liveRoot.whyNotChanged(command);

  @override
  void whyNotMayHaveChanged() {
    if (_active) _root._checkWhyNot();
  }

  @override
  void batch(void Function() writes) => _root.batch(writes);

  @override
  Future<void> settle() => _root.settle();

  late final OwnerGroup _group = OwnerGroup(this);

  @override
  void sync() => _group.sync();

  @override
  IRawParticipant ofOwner(String name) =>
      _liveRoot._ofOwnerAs(who.ofOwner(name));

  @override
  void dispose() {
    if (!_active) return;
    try {
      _group.dispose();
    } finally {
      _root._withdraw(who);
    }
  }
}
