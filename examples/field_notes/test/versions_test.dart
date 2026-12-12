import 'package:field_notes/session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:notes_words/notes_words.dart';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart' show wordVersion;

part 'versions_test.g.dart';

@Vocabulary('notes')
abstract class Filing {
  @CommandWord('add')
  void add({@Length(max: 200) required String text});

  @CommandWord('add', version: 2)
  void addToFolder({
    @Length(max: 200) required String text,
    required String folder,
  });
}

final class FilingOwner extends FilingOwnerBase {
  final saved = <({String text, String folder})>[];

  @override
  void add({required String text}) => addToFolder(text: text, folder: 'Inbox');

  @override
  void addToFolder({required String text, required String folder}) {
    saved.add((text: text, folder: folder));
  }
}

void main() {
  test('old and new clients can use the same notebook', () async {
    final host = Host();
    addTearDown(host.dispose);
    final owner = FilingOwner();
    host.participant(
      notebook,
      owners: [owner],
      access: WordAccess(callers: Callers.only(['user'])),
    );
    final user = host.participant(editor);
    final old = INotesClient(participant: user, target: notebook);
    final current = IFilingClient(participant: user, target: notebook);
    expect(FilingCommand.add.name, 'notes.add');
    expect(FilingCommand.addToFolder.name, 'notes.add.v2');
    expect(wordVersion(FilingCommand.addToFolder.name), (
      word: 'notes.add',
      version: 2,
    ));
    expect(old.status(NotesCommand.add), isA<WordReady>());
    expect(current.status(FilingCommand.addToFolder), isA<WordReady>());

    await old.add(text: 'River');
    await current.addToFolder(text: 'Bridge', folder: 'Survey');
    expect(owner.saved, [
      (text: 'River', folder: 'Inbox'),
      (text: 'Bridge', folder: 'Survey'),
    ]);
  });

  test('a v1 owner has no automatic v2 route', () async {
    final session = await Session.open(autoPin: false);
    addTearDown(session.close);
    final current = IFilingClient(
      participant: session.host.participant(const Principal('user', 'new')),
      target: notebook,
    );
    expect(current.status(FilingCommand.add), isA<WordReady>());
    expect(current.status(FilingCommand.addToFolder), isA<WordMissing>());
  });
}
