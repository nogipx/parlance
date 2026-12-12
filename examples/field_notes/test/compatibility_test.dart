import 'package:field_notes/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_words/notes_words.dart';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart' show HostRegistry;

part 'compatibility_test.g.dart';

// A deployed owner that accepts less than the editor was built to send.
@Vocabulary('notes')
abstract class ShortNotes {
  @CommandWord('add')
  void add({@Length(max: 100) required String text});
}

final class ShortNotebook extends ShortNotesOwnerBase {
  final saved = <String>[];
  @override
  void add({required String text}) => saved.add(text);
}

void main() {
  test('the live schema runs before the guard and handler', () async {
    final session = await Session.open(autoPin: false);
    addTearDown(session.close);
    final notes = session.notes;
    expect(notes.status(NotesCommand.add), isA<WordReady>());

    Matcher refused(Refusal code) => throwsA(
      isA<CallNotDone>().having(
        (e) => (e.result as CallRefused).code,
        'code',
        code,
      ),
    );
    await expectLater(
      notes.add(text: ' ' * 201),
      refused(Refusal.invalidParams),
    );
    await expectLater(notes.add(text: '   '), refused(Refusal.denied));
    expect(session.model.snapshot, isEmpty);

    await notes.add(text: 'x' * 200);
    expect(session.model.snapshot.single.text.length, 200);
  });

  test('detect a smaller live limit before calling', () async {
    final host = Host();
    addTearDown(host.dispose);
    final owner = ShortNotebook();
    host.participant(
      notebook,
      owners: [owner],
      access: WordAccess(callers: Callers.only(['user'])),
    );
    final client = INotesClient(
      participant: host.participant(editor),
      target: notebook,
    );
    final issue = host.registry.mismatches.single;
    expect(issue.by, editor);
    expect(issue.breaks.single.path, 'params.fields.text.type.maxLength');
    expect(issue.breaks.single.certain, isFalse);
    expect(client.status(NotesCommand.add), isA<WordMismatch>());
    expect(client.status(NotesState.all), isA<WordMissing>());
    expect(
      client.mismatches.values.single.single.path,
      issue.breaks.single.path,
    );
    await client.add(text: 'River');
    await expectLater(
      client.add(text: 'x' * 150),
      throwsA(
        isA<CallNotDone>().having(
          (e) => (e.result as CallRefused).code,
          'code',
          Refusal.invalidParams,
        ),
      ),
    );
    expect(owner.saved, ['River']);
  });
}
