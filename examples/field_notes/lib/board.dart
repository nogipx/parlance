import 'package:notes_words/notes_words.dart';
import 'package:parlance/schema.dart';

import 'board_words.dart';

final class PinBoard extends BoardOwnerBase {
  PinBoard(Principal notebook) {
    final notes = INotesClient.of(owner: this, target: notebook);
    pinned.set('');
    latest.set('');
    hear(fact: notes.added, onData: (note) => latest.set(note.id));
    guard(
      id: 'known-note',
      word: BoardCommand.pin,
      check: (call) {
        final exists = notes.all.value?.any((n) => n.id == call.params.noteId);
        return exists == true ? null : 'Unknown note';
      },
    );
  }

  @override
  void pin({required String noteId}) => pinned.set(noteId);

  @override
  String? whyNotClear() => pinned.value == '' ? 'Nothing pinned' : null;

  @override
  void clear() => pinned.set('');
}
