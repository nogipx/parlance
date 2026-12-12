import 'dart:async';

import 'package:clock/clock.dart' show Clock;

import '../registry/access.dart';
import '../registry/address.dart';
import '../registry/cause.dart';
import '../registry/compat.dart' show WordBreak;
import '../registry/descriptors.dart';
import '../registry/ids.dart' show checkVocabularyName, checkWordName;
import '../registry/json.dart' show jsonEquals;
import '../registry/messages.dart';
import '../registry/registry.dart';
import '../registry/shapes.dart';
import '../registry/streams.dart';
import '../registry/words.dart';
import '../view/view.dart';
import 'owner.dart';

export '../registry/access.dart' show WordAccess;
export '../registry/descriptors.dart' show WordRole;

part 'addressed_words.dart';
part 'targets.dart';

/// A state snapshot (null id and cause) or a committed write with its identity.
/// A null value clears the baseline, including on loss of access.
typedef StateEvent<T> = ({T? value, String? id, Cause? cause});

/// A participant asked for what it may not do: a word outside its
/// vocabularies, a right it lacks, an act as someone else (SPEC §22.2).
final class NotPermitted extends StateError {
  /// Told as it is.
  NotPermitted(super.message);

  @override
  String toString() => 'NotPermitted: $message';
}

/// What a participant may do beyond defining words in its vocabularies
/// (SPEC §22.2). Each check answers why not, or null to allow.
final class ParticipantRights {
  /// Const constructor; null: no further check.
  const ParticipantRights({this.define, this.speakFor});

  /// Define the word [call] names, one in its vocabularies: a further
  /// check (readers or callers that name outsiders). Null: every word in
  /// its vocabularies.
  final String? Function(DefineCall call)? define;

  /// Say a fact on behalf of another ([SpeakForCall]): its cause is
  /// theirs, and so are the rights of what follows from it. Null: no one.
  final String? Function(SpeakForCall call)? speakFor;

  /// Defines in its vocabularies, and nothing more.
  static const none = ParticipantRights();
}

/// A word a participant asks to define, as its rights judge it
/// ([ParticipantRights.define]): who asks, the word and what it is, and
/// who it says may read it or call it. What a check is told may grow; a
/// check written now keeps working.
final class DefineCall {
  DefineCall._(this.by, this.word, this.role, {this.readers, this.callers});

  /// The participant that defines it.
  final Principal by;

  /// Its name.
  final String word;

  /// What it is.
  final WordRole role;

  /// Who may read a state or hear a fact; null for a command or a query,
  /// or when it names none.
  final Callers? readers;

  /// Who may call a command or ask a query; null for a state or a fact.
  final Callers? callers;
}

/// A fact a participant asks to say on behalf of another, as its rights
/// judge it ([ParticipantRights.speakFor]). What a check is told may grow.
final class SpeakForCall {
  SpeakForCall._(this.speaker, this.by, this.fact);

  /// The participant that says it.
  final Principal speaker;

  /// On whose behalf it is said, as `say(by:)` names them.
  final Principal by;

  /// The fact.
  final String fact;
}

/// [speaker] saying [fact] on behalf of [by], as its rights judge it: the
/// library's.
SpeakForCall speakForCallOf(Principal speaker, Principal by, String fact) =>
    SpeakForCall._(speaker, by, fact);

/// [d] as [who]'s rights judge it: the library's.
DefineCall defineCallOf(Principal who, Descriptor d) => switch (d) {
  DataStreamDescriptor(:final readers, :final kind) => DefineCall._(
    who,
    d.name,
    d.role,
    readers: kind == 'serverStream' ? readers : null,
    callers: kind == 'serverStream' ? null : readers,
  ),
  StateDescriptor(:final readers) => DefineCall._(
    who,
    d.name,
    d.role,
    readers: readers,
  ),
  FactDescriptor(:final readers) => DefineCall._(
    who,
    d.name,
    d.role,
    readers: readers,
  ),
  CommandDescriptor(:final callers) => DefineCall._(
    who,
    d.name,
    d.role,
    callers: callers,
  ),
  QueryDescriptor(:final callers) => DefineCall._(
    who,
    d.name,
    d.role,
    callers: callers,
  ),
};

/// What the library does with a participant's [WordAccess] as it defines
/// its words: not the app's.
extension WordAccessOf on WordAccess {
  /// [d] with [readers] as its readers when it names none.
  StateDescriptor state(StateDescriptor d) =>
      d.readers != null || readers == null
      ? d
      : StateDescriptor(
          d.name,
          type: d.type,
          key: d.key,
          readers: readers,
          meta: d.meta,
        );

  /// [d] with [readers] as its readers when it names none.
  FactDescriptor fact(FactDescriptor d) => d.readers != null || readers == null
      ? d
      : FactDescriptor(d.name, type: d.type, readers: readers, meta: d.meta);

  /// Resolves reader access for server streams and caller access for inputs.
  DataStreamDescriptor dataStream(DataStreamDescriptor d) {
    if (d.readers != null) return d;
    if (d.input != null) return d.withAccess(callersOf(d.name, null));
    return readers == null ? d : d.withAccess(readers!);
  }

  /// [callers], else [readers], else everyone: who may ask a query, as who
  /// may read a state.
  Callers askersOf(Callers? callers) => callers ?? readers ?? Callers.anyone;

  /// [callers], else [this.callers]; a command with neither is refused at once.
  Callers callersOf(String command, Callers? callers) =>
      callers ??
      this.callers ??
      (throw ArgumentError(
        '$command names no callers, and its participant no default: '
        'say who may call it',
      ));
}

/// A part of the app as it speaks (SPEC §22): it sees the registry only
/// through this, as one principal, [who]. It reads, watches, hears and
/// calls what [who] may (as the view it is, [IRegistryView]); it defines
/// words only in its vocabularies, through its owners, and writes and
/// says them as [who]. The same
/// whether the registry is in this process or across a connection.
///
/// `main` makes one per part and hands it over; the part never gets the
/// registry itself, so what its words' callers and readers say holds for
/// it. Frozen (`schema.dart`): what it shows is never taken away; only the
/// library makes one, so it may grow. Not to be implemented: a test makes
/// one of a `TestHost`.
abstract interface class IParticipant implements IHandle {
  /// Who it speaks as.
  Principal get who;

  /// Runs [writes], its writes and facts committed as one tick.
  void batch(void Function() writes);

  /// Completes when the registry has done all it asked so far, what it
  /// sees of the catalog (so [status] too) and of the states is as of
  /// then, and its listeners were told: what a test waits for after it
  /// acted, in place of a delay. In this process after a turn of the event
  /// loop, across a connection once its copy reached the host. Across a
  /// connection cut off from the host it throws `HostUnreachable`: what
  /// the host has and has not done cannot be known from here.
  Future<void> settle();

  /// Writes what every owner attached to it has now (what each
  /// `follow`s), as one tick: for a host whose model tells it changed
  /// (`controller.addListener(p.sync)`) where an owner's `follow(on:)`
  /// cannot hear it.
  void sync();

  /// Withdraws its owners, the last attached first, then everything it
  /// defined, registered and added, its owners' too: a scope (a user's
  /// session, a feature) leaves nothing of itself, and its vocabularies are
  /// free again. In the host's process at once; across a connection once
  /// the host heard it, which `IRemoteParticipant.dispose` completes on.
  @override
  void dispose();
}

/// A participant as the library and its tools have it: all it does by
/// name and descriptor, beside its typed words. Every participant the
/// library makes is one ([RawAccess.raw]). Not frozen: it changes
/// as the library does.
abstract interface class IRawParticipant
    implements IParticipant, IRegistryView {
  /// The catalog as it sees it (SPEC §22): the words, what it may call and
  /// read, what cannot run now; what an agent or an editor shows of it.
  Future<Map<String, Object?>> describe();

  /// Why [state] (of [key]) is as it is (SPEC §9): its value, its last
  /// change, the calls that led to it. Refused ([NotPermitted]) when it may
  /// not read it; counted as its use of the word (§6.8).
  Future<Explanation> explain(
    String state, {
    String? key,
    int historyCount = 0,
  });

  /// Inspect a call made or served by this participant, within retained history.
  Future<Map<String, Object?>> inspectCall(String id);

  /// Told when the catalog changes: a word came, went or changed access.
  Stream<void> get catalogChanges;

  /// Policy revision used to reject stale queued state snapshots.
  int accessRevision(String word);

  /// Its vocabularies' names, the first word of the names it may define:
  /// `orders` for `orders.cancel`.
  Set<String> get vocabularyNames;

  /// Who may read and call its words when a word does not say.
  WordAccess get access;

  /// Where it reads the time: the registry's clock in the host's process,
  /// this process's across a connection (a test host's, in a test).
  Clock get clock;

  /// The value of [state] (of [key]) now, then on every change; null
  /// alone when [who] may not read it.
  Stream<Object?> watch(String state, {String? key});

  /// Observe the initial snapshot and individual committed writes. Fresh
  /// snapshots after resubscription or access changes have no message id.
  Stream<StateEvent<T>> watchEvents<T>(
    String state,
    Shape<T> shape, {
    String? key,
  });

  /// [watch] as [shape] has it (SPEC §18).
  Stream<T?> watchAs<T>(String state, Shape<T> shape, {String? key});

  /// Calls [command] as [who]. A handler's nested call passes [cause]
  /// (`call.causeFor(who)`), so it follows from the call being served.
  /// When [cancel] is cancelled first, it answers `cancelled`
  /// ([CallCancelled]): not run if its handler had not begun, its handler
  /// told (`expired`) if it had. Across a connection the host is told
  /// only when it speaks `cancel` and the word reaches it: else the call
  /// may run to its end untold.
  @override
  Future<CallResult<Object?>> call(
    String command,
    Map<String, Object?> params, {
    String? id,
    Cause? cause,
    CancellationToken? cancel,
  });

  /// [call] with [params] as [shape] has them (SPEC §18).
  @override
  Future<CallResult<Object?>> callAs(
    String command,
    Object? params,
    Shape<Object?> shape, {
    String? id,
    Cause? cause,
    CancellationToken? cancel,
  });

  /// Defines a state of its own, with [who] its only writer; readers
  /// from [access] when [d] names none. Given its values' [shape], its
  /// handle takes Dart values when the registry keeps them so (SPEC §18).
  IStateHandle defineState(StateDescriptor d, {Shape<Object?>? shape});

  /// Defines a command of its own, served by [handler]. Given the shapes
  /// of its [params] and what it [returns], its handler gets and answers
  /// Dart values where the registry keeps them so (SPEC §18).
  IHandle defineCommand(
    CommandDescriptor d,
    CommandHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? returns,
  });

  /// Defines a query of its own, answered by [handler] (SPEC §6.6), its
  /// shapes as [defineCommand]'s.
  IHandle defineQuery(
    QueryDescriptor d,
    CommandHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? returns,
  });

  /// Defines a stream provided on each subscription.
  IHandle defineStream(
    DataStreamDescriptor d,
    StreamHandler handler, {
    WhyNot? whyNot,
    Shape<Object?>? params,
    Shape<Object?>? item,
    Shape<Object?>? input,
  });

  /// Opens a lazy single-subscription stream; no automatic retry or resume.
  Stream<T> openStream<T>(
    String name,
    Object? params,
    Shape<Object?> paramsShape,
    Shape<T> itemShape, {
    CancellationToken? cancel,
    Stream<Object?>? input,
    Shape<Object?>? inputShape,
    String kind = 'serverStream',
  });

  /// Defines a fact of its own, with [who] its owner; readers from
  /// [access] when [d] names none. Given its payloads' [shape], its handle
  /// takes Dart values when the registry keeps them so (SPEC §18).
  IFactHandle defineFact(FactDescriptor d, {Shape<Object?>? shape});

  /// A guard (SPEC §10) on calls of its own commands only: what it judges
  /// is its own, never another's command.
  /// The registry knows it as `<who>#<id>`: refusals and call records
  /// name it so, and another participant's guard of the same [id] is
  /// another guard.
  IHandle addGuard(String id, GuardCheck check);

  /// The whyNot of [command], its own, would answer otherwise
  /// now, though no tick says so: it reads what the registry does not keep.
  void whyNotChanged(String command);

  /// The whyNot of each of its commands may answer otherwise
  /// now: each is asked again, and a status told where it changed.
  void whyNotMayHaveChanged();

  /// It for its owner [name] (SPEC §22.3): speaking as `who.ofOwner(name)`
  /// (`home@house`), in the same vocabularies with the same rights, so
  /// what each owner does is told as that owner's in causes, records and
  /// `explain`. One of an owner has no owners (`StateError`). The library
  /// names an owner by its vocabulary.
  IRawParticipant ofOwner(String name);

  /// The participant this one speaks for an owner of, or itself when it
  /// speaks for none: what a guard of every command it serves is added
  /// on.
  IRawParticipant get whole;
}

/// [answer], as a handler served by [p] gave it; its owner told once
/// it is given.
FutureOr<R> _served<R>(IParticipant p, FutureOr<R> answer) {
  if (answer is Future<R>) {
    return answer.whenComplete(() => ownerServed(p));
  }
  ownerServed(p);
  return answer;
}

/// Every participant is raw underneath ([IRawParticipant]): the library's
/// way in, and its tools'.
extension RawAccess on IParticipant {
  /// The raw participant beneath.
  IRawParticipant get raw => this as IRawParticipant;
}

/// The one door typed words are reached by (SPEC §23): the owner base
/// defines and serves through it, the client reads, watches, calls and
/// hears. It is the generator's contract, frozen with `schema.dart`, and
/// not a way to write an app by hand: a part uses a client, an owner its
/// base. A tool with words named at run time (`StateWordOf`) takes it too.
final class GeneratedWords {
  GeneratedWords._(this._resolve, this._owner, this._target);

  /// The words through [participant].
  factory GeneratedWords({
    required IParticipant participant,
    required Principal target,
  }) {
    WordAddress(target, 'check.word');
    final raw = participant.raw;
    return GeneratedWords._(() => raw, null, () => target);
  }

  /// The words through the participant [owner] is attached to, found when
  /// they are used: an owner's client, made in its constructor. Used
  /// before it is attached, a read or a call throws a [StateError]; a
  /// stream waits until it is listened to ([later]).
  static GeneratedWords of({required IOwner owner, required Principal target}) {
    WordAddress(target, 'check.word');
    return GeneratedWords._(
      () => OwnerParticipant(owner).participant.raw,
      owner,
      () => target,
    );
  }

  /// The owner's own publication target; definitions cannot claim another.
  factory GeneratedWords.own(IParticipant participant) => GeneratedWords._(
    () => participant.raw,
    null,
    () => participant.who.whole,
  );

  final Principal Function() _target;

  final IRawParticipant Function() _resolve;
  final IOwner? _owner;

  /// The state [word], for the owner base to define.
  GeneratedState<T> state<T>(IStateWord<T> word) =>
      GeneratedState._(_resolve(), _StateAt(word, _target));

  /// The command [word], for the owner base to serve and the client to
  /// call.
  GeneratedCommand<P, R> command<P, R>(ICommandWord<P, R> word) =>
      GeneratedCommand._(_resolve(), _CommandAt(word, _target));

  /// The fact [word], for the owner base to define.
  GeneratedFact<T> fact<T>(IFactWord<T> word) =>
      GeneratedFact._(_resolve(), _FactAt(word, _target));

  /// The query [word], for the owner base to serve and the client to ask.
  GeneratedQuery<P, R> query<P, R>(IQueryWord<P, R> word) =>
      GeneratedQuery._(_resolve(), _QueryAt(word, _target));

  /// The stream [word], for the owner base or the client.
  GeneratedServerStream<P, T> serverStream<P, T>(
    IServerStreamWord<P, T> word,
  ) => GeneratedServerStream._(_resolve, _ServerStreamAt(word, _target));

  /// The state [word] as a part reads it ([IStateOf]).
  IStateOf<T> stateOf<T>(IStateWord<T> word) =>
      _StateOf(this, _StateAt(word, _target));

  /// The keyed state [word] as a part reads it ([IKeyedOf]).
  IKeyedOf<T> keyedOf<T>(IStateWord<T> word) =>
      _KeyedOf(this, _StateAt(word, _target));

  /// The fact [word] as a part hears it ([IFactOf]).
  IFactOf<T> factOf<T>(IFactWord<T> word) =>
      _FactOf(this, _FactAt(word, _target));

  /// The client stream as served or invoked by generated code.
  GeneratedClientStream<P, I, R> clientStream<P, I, R>(
    IClientStreamWord<P, I, R> word,
  ) => GeneratedClientStream._(_resolve, _ClientStreamAt(word, _target));

  /// The bidirectional stream as served or invoked by generated code.
  GeneratedBidiStream<P, I, O> bidiStream<P, I, O>(
    IBidiStreamWord<P, I, O> word,
  ) => GeneratedBidiStream._(_resolve, _BidiStreamAt(word, _target));

  /// [make]'s stream, made when it is listened to: an owner's client hands
  /// out its streams before the owner is attached, and its tools listen
  /// to them once it is.
  Stream<T> later<T>(Stream<T> Function() make) =>
      _owner == null ? make() : _Later(make);

  /// Tells the registry the code was built against [words] (SPEC §6.9):
  /// an owner's client once the owner is attached.
  void builtAgainst(Iterable<IWord> words, {String? from}) {
    if (_owner case final o?) {
      OwnerParticipant(o).whenAttached(
        (p) => p.raw.builtAgainst(
          words.map((w) => _wordAt(w, _target)),
          from: from,
        ),
      );
    } else {
      _resolve().builtAgainst(
        words.map((w) => _wordAt(w, _target)),
        from: from,
      );
    }
  }

  /// Whether [word] is there now, as this code was built against it.
  WordStatus status(IWord word) =>
      wordStatus(_resolve(), _wordAt(word, _target));

  /// [status], then whenever it changes.
  Stream<WordStatus> statusChanges(IWord word) =>
      later(() => wordStatusChanges(_resolve(), _wordAt(word, _target)));

  /// Each of [words] there but not as this code was built against.
  Map<String, List<WordBreak>> mismatches(Iterable<IWord> words) =>
      wordMismatches(_resolve(), words.map((w) => _wordAt(w, _target)));
}

final class _StateOf<T> implements IStateOf<T> {
  _StateOf(this._w, this._word);
  final GeneratedWords _w;
  final IStateWord<T> _word;

  @override
  T? get value => _w._resolve().readAs(_word.name, _word.shape);

  @override
  Stream<T?> get changes =>
      _w.later(() => _w._resolve().watchAs(_word.name, _word.shape));

  @override
  String toString() => '${_word.name} = $value';
}

final class _KeyedOf<T> implements IKeyedOf<T> {
  _KeyedOf(this._w, this._word);
  final GeneratedWords _w;
  final IStateWord<T> _word;

  @override
  T? of(String key) => _w._resolve().readAs(_word.name, _word.shape, key: key);

  /// As [readAll] lists the key: a stored null counts as there.
  @override
  bool has(String key) => _w._resolve().readAll(_word.name).containsKey(key);

  /// As [of] reads each: the owner's own values in its process, and one
  /// that cannot be read left out, as [of] answers null for it.
  @override
  Map<String, T> get all => {
    for (final MapEntry(:key, :value)
        in _w._resolve().readAllAs(_word.name, _word.shape).entries)
      ?key: value,
  };

  @override
  Iterable<String> get keys => all.keys;

  @override
  Stream<T?> changesOf(String key) =>
      _w.later(() => _w._resolve().watchAs(_word.name, _word.shape, key: key));

  @override
  Stream<Map<String, T>> get changes => _w.later(() {
    final p = _w._resolve();
    return Stream<(int, Map<String, T>)>.multi((c) {
      void tell() =>
          c.add((p.accessRevision(_word.name), readingSubscription(() => all)));
      tell();
      final sub = p
          .changes({_word.name})
          .listen((_) => tell(), onError: c.addError, onDone: c.close);
      c.onPause = sub.pause;
      c.onResume = sub.resume;
      c.onCancel = sub.cancel;
    }).map(
      (event) => event.$1 == p.accessRevision(_word.name)
          ? event.$2
          : readingSubscription(() => all),
    );
  });

  @override
  String toString() => '${_word.name} = $all';
}

final class _FactOf<T> implements IFactOf<T> {
  _FactOf(this._w, this._word);
  final GeneratedWords _w;
  final IFactWord<T> _word;

  @override
  Stream<T> get payloads => facts.map((f) => f.payload);

  @override
  Stream<Fact<T>> get facts => _w.later(
    () => _w
        ._resolve()
        .factsAs(_word.name, _word.shape)
        .map((f) => factIn(f.$1, f.$2)),
  );

  @override
  Future<List<Fact<T>>> recent(int count) async => [
    for (final m in await _w._resolve().recent(_word.name, count))
      factIn(_word.shape.fromJson(m.payload), m),
  ];

  @override
  String toString() => _word.name;
}

/// A stream made anew for each listener, when it listens.
final class _Later<T> extends Stream<T> {
  _Later(this._make);
  final Stream<T> Function() _make;

  @override
  bool get isBroadcast => true;

  @override
  StreamSubscription<T> listen(
    void Function(T event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _make().listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}

/// A state as the generated owner base defines it ([GeneratedWords.state]):
/// the generator's contract, not a way to write by hand.
final class GeneratedState<T> {
  GeneratedState._(this._p, this._word);

  final IRawParticipant _p;
  final IStateWord<T> _word;

  /// Defines it as the participant's own; [readers], else who may read its
  /// words (`access.readers`), else everyone.
  IStateWriterOf<T> define({
    Callers? readers,
    Map<String, Object?> meta = const {},
  }) => StateWriterOf(
    _p.defineState(
      StateDescriptor(
        _word.name,
        type: _word.shape.type,
        key: _word.key,
        readers: readers,
        meta: meta,
      ),
      shape: _word.shape,
    ),
    _word.shape,
  );
}

/// A fact as the generated owner base defines it ([GeneratedWords.fact]).
final class GeneratedFact<T> {
  GeneratedFact._(this._p, this._word);

  final IRawParticipant _p;
  final IFactWord<T> _word;

  /// Defines it as the participant's own; [readers] as a state's.
  IFactSayerOf<T> define({
    Callers? readers,
    Map<String, Object?> meta = const {},
  }) => FactSayerOf(
    _p.defineFact(
      FactDescriptor(
        _word.name,
        type: _word.shape.type,
        readers: readers,
        meta: meta,
      ),
      shape: _word.shape,
    ),
    _word.shape,
  );
}

/// A command as the generated owner base serves it and its client calls
/// it ([GeneratedWords.command]).
final class GeneratedCommand<P, R> {
  GeneratedCommand._(this._p, this._word);

  final IRawParticipant _p;
  final ICommandWord<P, R> _word;

  /// Defines it as the participant's own (SPEC §6.2), served by [handler]
  /// of its params (SPEC §23.4): what the handler does follows from the
  /// call. [callers], else the participant's default (`access.callers`);
  /// [whyNot] says why it cannot run now, or null. A word that only
  /// answers is a query ([IQueryWord]), not a command.
  IHandle serve(
    FutureOr<R> Function(P params) handler, {
    Callers? callers,
    Duration deadline = defaultDeadline,
    Map<String, Object?> meta = const {},
    String? Function()? whyNot,
  }) => _p.defineCommand(
    CommandDescriptor(
      _word.name,
      params: _word.params.type,
      returns: _word.returns?.type,
      callers: _p.access.callersOf(_word.name, callers),
      deadline: deadline,
      meta: meta,
    ),
    _word.serve((params) => _served(_p, handler(params))),
    whyNot: whyNot,
    params: _word.params,
    returns: _word.returns,
  );

  /// Calls it with [params] as the participant, under [id] when given (a
  /// retry with the same id runs once). When [cancel] is cancelled first,
  /// it answers `cancelled` ([CallCancelled]).
  Future<CallResult<R>> call(
    P params, {
    String? id,
    CancellationToken? cancel,
  }) async => _word.answer(
    await _p.callAs(_word.name, params, _word.params, id: id, cancel: cancel),
  );
}

/// A query as the generated owner base serves it and its client asks it
/// ([GeneratedWords.query]).
final class GeneratedQuery<P, R> {
  GeneratedQuery._(this._p, this._word);

  final IRawParticipant _p;
  final IQueryWord<P, R> _word;

  /// Defines it as the participant's own, answered by [handler] of its
  /// params (SPEC §23.4); [askers], else who may read its words
  /// (`access.readers`), else everyone. [whyNot] says why it cannot be
  /// asked now, or null.
  IHandle serve(
    FutureOr<R> Function(P params) handler, {
    Callers? askers,
    Duration deadline = defaultDeadline,
    Map<String, Object?> meta = const {},
    String? Function()? whyNot,
  }) => _p.defineQuery(
    _word.describeWith(
      askers: _p.access.askersOf(askers),
      deadline: deadline,
      meta: meta,
    ),
    _word.serve((params) => _served(_p, handler(params))),
    whyNot: whyNot,
    params: _word.params,
    returns: _word.returns,
  );

  /// Asks it as the participant; asking again asks again. When [cancel]
  /// is cancelled first, it answers `cancelled` ([CallCancelled]): a query
  /// changes nothing, so nothing of it stands.
  Future<CallResult<R>> ask(P params, {CancellationToken? cancel}) async =>
      _word.answer(
        await _p.callAs(_word.name, params, _word.params, cancel: cancel),
      );
}

/// A stream as its generated owner serves it and its client opens it.
final class GeneratedServerStream<P, T> {
  GeneratedServerStream._(this._resolve, this._word);
  final IRawParticipant Function() _resolve;
  final IServerStreamWord<P, T> _word;

  /// Defines its factory. The owner chooses how its source is shared.
  IHandle serve(
    Stream<T> Function(P params) handler, {
    Callers? readers,
    Map<String, Object?> meta = const {},
    WhyNot? whyNot,
  }) => _resolve().defineStream(
    ServerStreamDescriptor(
      _word.name,
      params: _word.params.type,
      type: _word.shape.type,
      readers: readers,
      meta: meta,
    ),
    (c) => handler(c.paramsAs(_word.params)).map(
      (x) => identical(c.itemShape, _word.shape) ? x : _word.shape.toJson(x),
    ),
    whyNot: whyNot,
    params: _word.params,
    item: _word.shape,
  );

  /// Creates a lazy, single-subscription stream. Only listen opens it.
  Stream<T> open(P params, {CancellationToken? cancel}) => LazyDataStream(
    () => _resolve().openStream(
      _word.name,
      params,
      _word.params,
      _word.shape,
      cancel: cancel,
    ),
  );
}

/// A client stream's generated owner and client operations.
final class GeneratedClientStream<P, I, R> {
  GeneratedClientStream._(this._resolve, this._word);
  final IRawParticipant Function() _resolve;
  final IClientStreamWord<P, I, R> _word;

  /// Serves this operation; inputs are subscribed only after admission.
  IHandle serve(
    Future<R> Function(P params, Stream<I> input) handler, {
    Callers? callers,
    Map<String, Object?> meta = const {},
    WhyNot? whyNot,
  }) => _resolve().defineStream(
    ClientStreamDescriptor(
      _word.name,
      params: _word.params.type,
      input: _word.input.type,
      type: _word.returns.type,
      callers: callers,
      meta: meta,
    ),
    (c) =>
        Stream.fromFuture(
          handler(c.paramsAs(_word.params), c.inputAs(_word.input)),
        ).map(
          (x) => identical(c.itemShape, _word.returns)
              ? x
              : _word.returns.toJson(x),
        ),
    whyNot: whyNot,
    params: _word.params,
    input: _word.input,
    item: _word.returns,
  );

  /// Starts an upload and waits for its final result.
  Future<R> call(P params, Stream<I> input, {CancellationToken? cancel}) =>
      LazyDataStream<R>(
        () => _resolve().openStream(
          _word.name,
          params,
          _word.params,
          _word.returns,
          input: input,
          inputShape: _word.input,
          kind: 'clientStream',
          cancel: cancel,
        ),
      ).single;
}

/// A bidi stream's generated owner and client operations.
final class GeneratedBidiStream<P, I, O> {
  GeneratedBidiStream._(this._resolve, this._word);
  final IRawParticipant Function() _resolve;
  final IBidiStreamWord<P, I, O> _word;

  /// Serves this operation; inputs are subscribed only after admission.
  IHandle serve(
    Stream<O> Function(P params, Stream<I> input) handler, {
    Callers? callers,
    Map<String, Object?> meta = const {},
    WhyNot? whyNot,
  }) => _resolve().defineStream(
    BidiStreamDescriptor(
      _word.name,
      params: _word.params.type,
      input: _word.input.type,
      type: _word.shape.type,
      callers: callers,
      meta: meta,
    ),
    (c) => handler(c.paramsAs(_word.params), c.inputAs(_word.input)).map(
      (x) => identical(c.itemShape, _word.shape) ? x : _word.shape.toJson(x),
    ),
    whyNot: whyNot,
    params: _word.params,
    input: _word.input,
    item: _word.shape,
  );

  /// Creates a lazy exchange; listening starts both directions.
  Stream<O> open(P params, Stream<I> input, {CancellationToken? cancel}) =>
      LazyDataStream<O>(
        () => _resolve().openStream(
          _word.name,
          params,
          _word.params,
          _word.shape,
          input: input,
          inputShape: _word.input,
          kind: 'bidiStream',
          cancel: cancel,
        ),
      );
}
