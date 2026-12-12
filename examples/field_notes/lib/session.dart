import 'package:notes_words/notes_words.dart';
import 'package:parlance/app.dart';
import 'package:parlance_links/parlance_links.dart';

import 'board.dart';
import 'board_words.dart';
import 'notebook.dart';

const notebook = Principal('module', 'notes');
const board = Principal('module', 'board');
const editor = Principal('user', 'local');
const automation = Principal('rule', 'pin');

final class Session {
  Session._(this.host, this.model) {
    host.participant(
      notebook,
      owners: [NotesAdapter(model)],
      access: WordAccess(callers: Callers.only(['user'])),
    );
    host.participant(
      board,
      owners: [PinBoard(notebook)],
      access: WordAccess(callers: Callers.only(['user', 'rule'])),
    );
    final user = host.participant(editor);
    notes = INotesClient(participant: user, target: notebook);
    pins = IBoardClient(participant: user, target: board);

    host.setParticipantAccess(
      automation,
      allowed: {
        WordAddress(notebook, NotesFact.added.name): WordRole.fact,
        WordAddress(board, BoardCommand.pin.name): WordRole.command,
      },
    );
    links = Links(host.participant(automation));
  }

  final Host host;
  final Notebook model;
  late final INotesClient notes;
  late final IBoardClient pins;
  late final Links links;

  static Future<Session> open({LogScope? log, bool autoPin = true}) async {
    final session = Session._(Host(log: log), Notebook());
    try {
      session._installAutoPin();
      if (!autoPin) session.autoPin = false;
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  void _installAutoPin() {
    links.add(
      Rule.on(notebook, NotesFact.added, id: 'pin-new-note')
          .mode(RunMode.latest)
          .call(board, BoardCommand.pin.from((note) => (noteId: note.id))),
    );
  }

  bool get autoPin => links.status('pin-new-note')!.enabled;

  set autoPin(bool value) {
    if (value) {
      links.enable('pin-new-note');
    } else {
      links.disable('pin-new-note');
    }
  }

  Future<void> close() async {
    await links.dispose();
    await host.dispose();
    await model.close();
  }
}
