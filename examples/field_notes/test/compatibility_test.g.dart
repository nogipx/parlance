// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'compatibility_test.dart';

// **************************************************************************
// VocabularyGenerator
// **************************************************************************

/// The commands of [ShortNotes].
enum ShortNotesCommand<P, R> implements ICommandWord<P, R> {
  add<ShortNotesAdd, void>(
    'notes.add',
    RecordShape<ShortNotesAdd>(
      {'text': Part(PlainShape(TextType(maxLength: 100)))},
      to: _$ShortNotesAddTo,
      from: _$ShortNotesAddFrom,
      get: _$ShortNotesAddAt,
    ),
    null,
  );

  const ShortNotesCommand(this.name, this.params, this.returns);
  @override
  final String name;
  @override
  final RecordShape<P> params;
  @override
  final Shape<R>? returns;
}

/// The owner base of [ShortNotes]: it defines every word, keeps what
/// the owner set of each state and writes it, says each fact
/// by a method of its params, and serves each command and
/// query by a handler of its params. What a handler writes,
/// says and calls follows from the call it serves.
abstract class ShortNotesOwnerBase implements IOwner {
  ShortNotesOwnerBase() {
    IOwner.made(
      this,
      define: _$define,
      write: _$write,
      vocabulary: ShortNotesVocabulary.definition,
    );
  }

  void _$define(IParticipant participant) {
    final p = GeneratedWords.own(participant);
    p.command(ShortNotesCommand.add).serve((x) => add(text: x.text));
  }

  /// What it set before it was attached, written once it is.
  var _$written = false;
  void _$write() {
    if (_$written) return;
    _$written = true;
  }

  /// Serves notes.add.
  void add({required String text});
}

/// The words of [ShortNotes] as a consumer uses them: what a part
/// that uses them takes, so a stand-in can be given in its
/// place.
abstract interface class IShortNotesClient {
  /// The words through [participant], here or across a connection:
  /// what `main` gives a part that uses them.
  factory IShortNotesClient({
    required IParticipant participant,
    required Principal target,
  }) = _$ShortNotesClient;

  /// The words through the participant [owner] is attached to,
  /// for an owner that uses them: made in its constructor, its
  /// streams heard (`hear`, `listen`) once it is attached.
  factory IShortNotesClient.of({
    required IOwner owner,
    required Principal target,
  }) = _$ShortNotesClient._of;

  /// Calls notes.add; a call not done throws [CallNotDone]. [cancel] cancels this call:
  /// once cancelled, it throws [CallNotDone] of `CallCancelled`.
  Future<void> add({required String text, CancellationToken? cancel});

  /// Whether [word] is there for the participant now, as this code was built
  /// against it: `WordMismatch`, saying where, when not (SPEC §6.5).
  WordStatus status(IWord word);

  /// [status], then whenever it changes.
  Stream<WordStatus> statusChanges(IWord word);

  /// Each word of [ShortNotes] there but not as this code was built against,
  /// with where it breaks; empty when all keep their promises. For a
  /// start in development: `assert(client.mismatches.isEmpty)`.
  Map<String, List<WordBreak>> get mismatches;
}

/// The words of [ShortNotes] through a participant, here or across
/// a connection. Made, it tells the registry the code was
/// built against them, for it to say where one is defined
/// otherwise (SPEC §6.9).
final class _$ShortNotesClient implements IShortNotesClient {
  _$ShortNotesClient({
    required IParticipant participant,
    required Principal target,
  }) : _$words = GeneratedWords(participant: participant, target: target) {
    _$words.builtAgainst(
      ShortNotesVocabulary.words,
      from: ShortNotesVocabulary.definition.from,
    );
  }

  _$ShortNotesClient._of({required IOwner owner, required Principal target})
    : _$words = GeneratedWords.of(owner: owner, target: target) {
    _$words.builtAgainst(
      ShortNotesVocabulary.words,
      from: ShortNotesVocabulary.definition.from,
    );
  }

  final GeneratedWords _$words;

  @override
  Future<void> add({required String text, CancellationToken? cancel}) async {
    final r = await _$words.command(ShortNotesCommand.add).call((
      text: text,
    ), cancel: cancel);
    if (r case CallDone(:final value)) return value;
    throw CallNotDone(r);
  }

  @override
  WordStatus status(IWord word) => _$words.status(word);

  @override
  Stream<WordStatus> statusChanges(IWord word) => _$words.statusChanges(word);

  @override
  Map<String, List<WordBreak>> get mismatches =>
      _$words.mismatches(ShortNotesVocabulary.words);
}

/// The vocabulary of [ShortNotes], independent of its publishing target.
abstract final class ShortNotesVocabulary {
  /// Its portable name, for discovery.
  static const String name = 'notes';

  /// Every typed word in this contract, for `schemaOf`.
  static const List<IWord> words = [...ShortNotesCommand.values];

  /// The definition an owner brings or a host grants to a guest.
  static const WordSet definition = WordSet(
    name,
    words,
    from: 'field_notes',
    dartName: 'ShortNotesVocabulary.definition',
  );
}

typedef ShortNotesAdd = ({String text});

Map<String, Object?> _$ShortNotesAddTo(ShortNotesAdd p) => {'text': p.text};

ShortNotesAdd _$ShortNotesAddFrom(Map<String, Object?> m) =>
    (text: m['text']! as String);

Object? _$ShortNotesAddAt(ShortNotesAdd p, int i) => p.text;
