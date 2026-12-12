// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'board_words.dart';

// **************************************************************************
// VocabularyGenerator
// **************************************************************************

/// The states of [Board].
enum BoardState<T> implements IStateWord<T> {
  pinned<String>('board.pinned', PlainShape(TextType())),
  latest<String>('board.latest', PlainShape(TextType()));

  const BoardState(this.name, this.shape, {this.key});
  @override
  final String name;
  @override
  final Shape<T> shape;
  @override
  final String? key;
}

/// The commands of [Board].
enum BoardCommand<P, R> implements ICommandWord<P, R> {
  pin<BoardPin, void>(
    'board.pin',
    RecordShape<BoardPin>(
      {'noteId': Part(PlainShape(TextType()))},
      to: _$BoardPinTo,
      from: _$BoardPinFrom,
      get: _$BoardPinAt,
    ),
    null,
  ),
  clear<(), void>('board.clear', RecordShape.none, null);

  const BoardCommand(this.name, this.params, this.returns);
  @override
  final String name;
  @override
  final RecordShape<P> params;
  @override
  final Shape<R>? returns;
}

/// The owner base of [Board]: it defines every word, keeps what
/// the owner set of each state and writes it, says each fact
/// by a method of its params, and serves each command and
/// query by a handler of its params. What a handler writes,
/// says and calls follows from the call it serves.
abstract class BoardOwnerBase implements IOwner {
  BoardOwnerBase() {
    IOwner.made(
      this,
      define: _$define,
      write: _$write,
      vocabulary: BoardVocabulary.definition,
    );
  }

  /// board.pinned: what this owner set last, read by `value`,
  /// written by `set` and `remove`.
  final Single<String> pinned = Single<String>();

  /// board.latest: what this owner set last, read by `value`,
  /// written by `set` and `remove`.
  final Single<String> latest = Single<String>();

  void _$define(IParticipant participant) {
    final p = GeneratedWords.own(participant);
    Single.attach(pinned, p.state(BoardState.pinned).define());
    Single.attach(latest, p.state(BoardState.latest).define());
    p.command(BoardCommand.pin).serve((x) => pin(noteId: x.noteId));
    p.command(BoardCommand.clear).serve((_) => clear(), whyNot: whyNotClear);
  }

  /// What it set before it was attached, written once it is.
  var _$written = false;
  void _$write() {
    if (_$written) return;
    _$written = true;
    Single.write(pinned);
    Single.write(latest);
  }

  /// Serves board.pin.
  void pin({required String noteId});

  /// Serves board.clear.
  void clear();

  /// Why board.clear cannot run now; null when it can.
  String? whyNotClear();
}

/// The words of [Board] as a consumer uses them: what a part
/// that uses them takes, so a stand-in can be given in its
/// place.
abstract interface class IBoardClient {
  /// The words through [participant], here or across a connection:
  /// what `main` gives a part that uses them.
  factory IBoardClient({
    required IParticipant participant,
    required Principal target,
  }) = _$BoardClient;

  /// The words through the participant [owner] is attached to,
  /// for an owner that uses them: made in its constructor, its
  /// streams heard (`hear`, `listen`) once it is attached.
  factory IBoardClient.of({required IOwner owner, required Principal target}) =
      _$BoardClient._of;

  /// board.pinned: its value now, and its changes.
  IStateOf<String> get pinned;

  /// board.latest: its value now, and its changes.
  IStateOf<String> get latest;

  /// Calls board.pin; a call not done throws [CallNotDone]. [cancel] cancels this call:
  /// once cancelled, it throws [CallNotDone] of `CallCancelled`.
  Future<void> pin({required String noteId, CancellationToken? cancel});

  /// Calls board.clear; a call not done throws [CallNotDone]. [cancel] cancels this call:
  /// once cancelled, it throws [CallNotDone] of `CallCancelled`.
  Future<void> clear({CancellationToken? cancel});

  /// Whether [word] is there for the participant now, as this code was built
  /// against it: `WordMismatch`, saying where, when not (SPEC §6.5).
  WordStatus status(IWord word);

  /// [status], then whenever it changes.
  Stream<WordStatus> statusChanges(IWord word);

  /// Each word of [Board] there but not as this code was built against,
  /// with where it breaks; empty when all keep their promises. For a
  /// start in development: `assert(client.mismatches.isEmpty)`.
  Map<String, List<WordBreak>> get mismatches;
}

/// The words of [Board] through a participant, here or across
/// a connection. Made, it tells the registry the code was
/// built against them, for it to say where one is defined
/// otherwise (SPEC §6.9).
final class _$BoardClient implements IBoardClient {
  _$BoardClient({required IParticipant participant, required Principal target})
    : _$words = GeneratedWords(participant: participant, target: target) {
    _$words.builtAgainst(
      BoardVocabulary.words,
      from: BoardVocabulary.definition.from,
    );
  }

  _$BoardClient._of({required IOwner owner, required Principal target})
    : _$words = GeneratedWords.of(owner: owner, target: target) {
    _$words.builtAgainst(
      BoardVocabulary.words,
      from: BoardVocabulary.definition.from,
    );
  }

  final GeneratedWords _$words;

  @override
  IStateOf<String> get pinned => _$words.stateOf(BoardState.pinned);

  @override
  IStateOf<String> get latest => _$words.stateOf(BoardState.latest);

  @override
  Future<void> pin({required String noteId, CancellationToken? cancel}) async {
    final r = await _$words.command(BoardCommand.pin).call((
      noteId: noteId,
    ), cancel: cancel);
    if (r case CallDone(:final value)) return value;
    throw CallNotDone(r);
  }

  @override
  Future<void> clear({CancellationToken? cancel}) async {
    final r = await _$words
        .command(BoardCommand.clear)
        .call((), cancel: cancel);
    if (r case CallDone(:final value)) return value;
    throw CallNotDone(r);
  }

  @override
  WordStatus status(IWord word) => _$words.status(word);

  @override
  Stream<WordStatus> statusChanges(IWord word) => _$words.statusChanges(word);

  @override
  Map<String, List<WordBreak>> get mismatches =>
      _$words.mismatches(BoardVocabulary.words);
}

/// The vocabulary of [Board], independent of its publishing target.
abstract final class BoardVocabulary {
  /// Its portable name, for discovery.
  static const String name = 'board';

  /// Every typed word in this contract, for `schemaOf`.
  static const List<IWord> words = [
    ...BoardState.values,
    ...BoardCommand.values,
  ];

  /// The definition an owner brings or a host grants to a guest.
  static const WordSet definition = WordSet(
    name,
    words,
    from: 'field_notes',
    dartName: 'BoardVocabulary.definition',
  );
}

typedef BoardPin = ({String noteId});

Map<String, Object?> _$BoardPinTo(BoardPin p) => {'noteId': p.noteId};

BoardPin _$BoardPinFrom(Map<String, Object?> m) =>
    (noteId: m['noteId']! as String);

Object? _$BoardPinAt(BoardPin p, int i) => p.noteId;
