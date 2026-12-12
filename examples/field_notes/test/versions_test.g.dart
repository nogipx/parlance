// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'versions_test.dart';

// **************************************************************************
// VocabularyGenerator
// **************************************************************************

/// The commands of [Filing].
enum FilingCommand<P, R> implements ICommandWord<P, R> {
  add<FilingAdd, void>(
    'notes.add',
    RecordShape<FilingAdd>(
      {'text': Part(PlainShape(TextType(maxLength: 200)))},
      to: _$FilingAddTo,
      from: _$FilingAddFrom,
      get: _$FilingAddAt,
    ),
    null,
  ),
  addToFolder<FilingAddToFolder, void>(
    'notes.add.v2',
    RecordShape<FilingAddToFolder>(
      {
        'text': Part(PlainShape(TextType(maxLength: 200))),
        'folder': Part(PlainShape(TextType())),
      },
      to: _$FilingAddToFolderTo,
      from: _$FilingAddToFolderFrom,
      get: _$FilingAddToFolderAt,
    ),
    null,
  );

  const FilingCommand(this.name, this.params, this.returns);
  @override
  final String name;
  @override
  final RecordShape<P> params;
  @override
  final Shape<R>? returns;
}

/// The owner base of [Filing]: it defines every word, keeps what
/// the owner set of each state and writes it, says each fact
/// by a method of its params, and serves each command and
/// query by a handler of its params. What a handler writes,
/// says and calls follows from the call it serves.
abstract class FilingOwnerBase implements IOwner {
  FilingOwnerBase() {
    IOwner.made(
      this,
      define: _$define,
      write: _$write,
      vocabulary: FilingVocabulary.definition,
    );
  }

  void _$define(IParticipant participant) {
    final p = GeneratedWords.own(participant);
    p.command(FilingCommand.add).serve((x) => add(text: x.text));
    p
        .command(FilingCommand.addToFolder)
        .serve((x) => addToFolder(text: x.text, folder: x.folder));
  }

  /// What it set before it was attached, written once it is.
  var _$written = false;
  void _$write() {
    if (_$written) return;
    _$written = true;
  }

  /// Serves notes.add.
  void add({required String text});

  /// Serves notes.add.v2.
  void addToFolder({required String text, required String folder});
}

/// The words of [Filing] as a consumer uses them: what a part
/// that uses them takes, so a stand-in can be given in its
/// place.
abstract interface class IFilingClient {
  /// The words through [participant], here or across a connection:
  /// what `main` gives a part that uses them.
  factory IFilingClient({
    required IParticipant participant,
    required Principal target,
  }) = _$FilingClient;

  /// The words through the participant [owner] is attached to,
  /// for an owner that uses them: made in its constructor, its
  /// streams heard (`hear`, `listen`) once it is attached.
  factory IFilingClient.of({required IOwner owner, required Principal target}) =
      _$FilingClient._of;

  /// Calls notes.add; a call not done throws [CallNotDone]. [cancel] cancels this call:
  /// once cancelled, it throws [CallNotDone] of `CallCancelled`.
  Future<void> add({required String text, CancellationToken? cancel});

  /// Calls notes.add.v2; a call not done throws [CallNotDone]. [cancel] cancels this call:
  /// once cancelled, it throws [CallNotDone] of `CallCancelled`.
  Future<void> addToFolder({
    required String text,
    required String folder,
    CancellationToken? cancel,
  });

  /// Whether [word] is there for the participant now, as this code was built
  /// against it: `WordMismatch`, saying where, when not (SPEC §6.5).
  WordStatus status(IWord word);

  /// [status], then whenever it changes.
  Stream<WordStatus> statusChanges(IWord word);

  /// Each word of [Filing] there but not as this code was built against,
  /// with where it breaks; empty when all keep their promises. For a
  /// start in development: `assert(client.mismatches.isEmpty)`.
  Map<String, List<WordBreak>> get mismatches;
}

/// The words of [Filing] through a participant, here or across
/// a connection. Made, it tells the registry the code was
/// built against them, for it to say where one is defined
/// otherwise (SPEC §6.9).
final class _$FilingClient implements IFilingClient {
  _$FilingClient({required IParticipant participant, required Principal target})
    : _$words = GeneratedWords(participant: participant, target: target) {
    _$words.builtAgainst(
      FilingVocabulary.words,
      from: FilingVocabulary.definition.from,
    );
  }

  _$FilingClient._of({required IOwner owner, required Principal target})
    : _$words = GeneratedWords.of(owner: owner, target: target) {
    _$words.builtAgainst(
      FilingVocabulary.words,
      from: FilingVocabulary.definition.from,
    );
  }

  final GeneratedWords _$words;

  @override
  Future<void> add({required String text, CancellationToken? cancel}) async {
    final r = await _$words.command(FilingCommand.add).call((
      text: text,
    ), cancel: cancel);
    if (r case CallDone(:final value)) return value;
    throw CallNotDone(r);
  }

  @override
  Future<void> addToFolder({
    required String text,
    required String folder,
    CancellationToken? cancel,
  }) async {
    final r = await _$words.command(FilingCommand.addToFolder).call((
      text: text,
      folder: folder,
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
      _$words.mismatches(FilingVocabulary.words);
}

/// The vocabulary of [Filing], independent of its publishing target.
abstract final class FilingVocabulary {
  /// Its portable name, for discovery.
  static const String name = 'notes';

  /// Every typed word in this contract, for `schemaOf`.
  static const List<IWord> words = [...FilingCommand.values];

  /// The definition an owner brings or a host grants to a guest.
  static const WordSet definition = WordSet(
    name,
    words,
    from: 'field_notes',
    dartName: 'FilingVocabulary.definition',
  );
}

typedef FilingAdd = ({String text});

Map<String, Object?> _$FilingAddTo(FilingAdd p) => {'text': p.text};

FilingAdd _$FilingAddFrom(Map<String, Object?> m) =>
    (text: m['text']! as String);

Object? _$FilingAddAt(FilingAdd p, int i) => p.text;

typedef FilingAddToFolder = ({String text, String folder});

Map<String, Object?> _$FilingAddToFolderTo(FilingAddToFolder p) => {
  'text': p.text,
  'folder': p.folder,
};

FilingAddToFolder _$FilingAddToFolderFrom(Map<String, Object?> m) =>
    (text: m['text']! as String, folder: m['folder']! as String);

Object? _$FilingAddToFolderAt(FilingAddToFolder p, int i) => switch (i) {
  0 => p.text,
  _ => p.folder,
};
