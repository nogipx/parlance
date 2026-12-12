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
    final rule = host.participant(
      automation,
      vocabularies: [const WordSet.open('rules')],
    );
    links = Links(rule, vocabulary: 'rules');
  }

  final Host host;
  final Notebook model;
  late final INotesClient notes;
  late final IBoardClient pins;
  late final Links links;

  static Future<Session> open({LogScope? log, bool autoPin = true}) async {
    final session = Session._(Host(log: log), Notebook());
    try {
      if (autoPin) await session.enableAutoPin();
      return session;
    } catch (_) {
      await session.close();
      rethrow;
    }
  }

  Future<void> enableAutoPin() async {
    await links.load([
      {
        'id': 'pin-new-note',
        'when': [
          {'fact': WordAddress(notebook, NotesFact.added.name).toString()},
        ],
        'do': [
          {
            'call': WordAddress(board, BoardCommand.pin.name).toString(),
            'params': {'noteId': r'$trigger.id'},
          },
        ],
      },
    ]);
    if (links.problems.isNotEmpty) throw StateError(links.problems.join(', '));
  }

  Future<void> close() async {
    await links.dispose();
    await host.dispose();
    await model.close();
  }
}
