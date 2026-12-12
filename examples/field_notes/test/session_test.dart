import 'package:field_notes/board_words.dart';
import 'package:field_notes/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_words/notes_words.dart';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart' show HostRegistry;

void main() {
  test('a note triggers the rule and preserves its causal trail', () async {
    final session = await Session.open();
    addTearDown(session.close);
    expect(session.pins.status(BoardCommand.clear), isA<WordUnavailable>());
    final pin = session.pins.pinned.changes.firstWhere((id) => id == 'n1');
    await session.notes.add(text: 'Map the river path');
    await pin.timeout(const Duration(seconds: 3));
    final why = session.host.registry.explain(
      WordAddress(board, BoardState.pinned.name).toString(),
    );
    expect(why.trail.map((e) => e.word), [
      'module/board/board.pin',
      'module/notes/notes.added',
      'module/notes/notes.add',
    ]);
    expect(why.trail.first.cause.by, automation);
    expect(session.pins.status(BoardCommand.clear), isA<WordReady>());
    await session.pins.clear();
    expect(session.pins.pinned.value, '');
  });

  test('import refreshes state without inventing a user event', () async {
    final session = await Session.open(autoPin: false);
    addTearDown(session.close);
    final imported = session.notes.all.changes.firstWhere(
      (items) => items?.isNotEmpty ?? false,
    );
    session.model.append('River map');
    await imported.timeout(const Duration(seconds: 3));
    expect(session.pins.latest.value, '');
    final heard = session.pins.latest.changes.firstWhere((id) => id == 'n2');
    await session.notes.add(text: 'River crossing');
    await heard.timeout(const Duration(seconds: 3));
    expect(session.pins.pinned.value, '');
    expect(await session.notes.search(text: 'cross').toList(), [
      (id: 'n2', text: 'River crossing'),
    ]);
    await session.pins.pin(noteId: 'n1');
    expect(session.pins.pinned.value, 'n1');
  });

  test('guards and publisher permissions reject different requests', () async {
    final session = await Session.open();
    addTearDown(session.close);
    final visitor = session.host.participant(const Principal('guest'));
    final reader = INotesClient(participant: visitor, target: notebook);
    final denied = isA<CallNotDone>().having(
      (e) => (e.result as CallRefused).code,
      'code',
      Refusal.denied,
    );
    expect(reader.status(NotesCommand.add), isA<WordNotPermitted>());
    await expectLater(session.notes.add(text: '  '), throwsA(denied));
    await expectLater(session.pins.pin(noteId: 'missing'), throwsA(denied));
    expect(session.notes.all.value, isEmpty);
  });

  test('adding a mandatory parameter breaks the old client', () {
    final before = schemaOf(NotesVocabulary.words);
    Map<String, Object?> withFolder({required bool optional}) => {
      ...before,
      'notes.add': {
        'is': 'command',
        'params': RecordType({
          'text': Field(TextType(maxLength: 200)),
          'folder': Field(const TextType(), optional: optional),
        }).toJson(),
      },
    };
    final compatible = withFolder(optional: true);
    expect(schemaBreaks(before, compatible), isEmpty);
    expect(schemaBreaks(compatible, before), isNotEmpty);
    final breaking = withFolder(optional: false);
    expect(schemaBreaks(before, breaking), [contains('params.fields.folder')]);
  });
}
