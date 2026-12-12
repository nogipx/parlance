import 'package:bloc/bloc.dart';
import 'package:notes_words/notes_words.dart';
import 'package:parlance/schema.dart';

import 'board_words.dart';

sealed class Action {
  const Action();
}

final class _Watch extends Action {}

final class Save extends Action {
  const Save(this.text);
  final String text;
}

final class Pin extends Action {
  const Pin(this.id);
  final String id;
}

final class ClearPin extends Action {}

typedef Screen = ({
  List<Note> notes,
  String? pinned,
  String? latest,
  bool canClear,
  bool saving,
  String? error,
});

final class NotesBloc extends Bloc<Action, Screen> {
  NotesBloc(this.notes, this.board) : super(_read(notes, board)) {
    on<_Watch>(_watch);
    on<Save>(_save);
    on<Pin>((event, emit) => _try(emit, () => board.pin(noteId: event.id)));
    on<ClearPin>((_, emit) => _try(emit, board.clear));
    add(_Watch());
  }

  final INotesClient notes;
  final IBoardClient board;

  static Screen _read(
    INotesClient notes,
    IBoardClient board, {
    bool saving = false,
    String? error,
  }) => (
    notes: notes.all.value ?? const <Note>[],
    pinned: board.pinned.value,
    latest: board.latest.value,
    canClear: board.status(BoardCommand.clear).ready,
    saving: saving,
    error: error,
  );

  Future<void> _watch(_Watch event, Emitter<Screen> emit) async {
    void refresh(Object? _) =>
        emit(_read(notes, board, saving: state.saving, error: state.error));
    await Future.wait([
      emit.onEach(notes.all.changes, onData: refresh),
      emit.onEach(board.pinned.changes, onData: refresh),
      emit.onEach(board.latest.changes, onData: refresh),
      emit.onEach(board.statusChanges(BoardCommand.clear), onData: refresh),
    ]);
  }

  Future<void> _save(Save event, Emitter<Screen> emit) async {
    await _try(emit, () => notes.add(text: event.text), saving: true);
  }

  Future<void> _try(
    Emitter<Screen> emit,
    Future<void> Function() call, {
    bool saving = false,
  }) async {
    if (state.saving) return;
    if (saving) emit(_read(notes, board, saving: true));
    try {
      await call();
      emit(_read(notes, board));
    } on CallNotDone catch (error) {
      emit(_read(notes, board, error: error.result.why ?? 'Command failed'));
    }
  }
}
