import 'dart:async';

import 'package:notes_words/notes_words.dart';
import 'package:parlance/schema.dart';

// An existing synchronous model. A background import can change it, too.
final class Notebook {
  final _changed = StreamController<void>.broadcast();
  Stream<void> get changes => _changed.stream;
  final _entries = <String, String>{};
  List<Note> get snapshot => List.unmodifiable([
    for (final entry in _entries.entries) (id: entry.key, text: entry.value),
  ]);

  String append(String text) {
    final id = 'n${_entries.length + 1}';
    _entries[id] = text;
    _changed.add(null);
    return id;
  }

  Future<void> close() => _changed.close();
}

final class NotesAdapter extends NotesOwnerBase {
  NotesAdapter(this.model) {
    follow(pull: _publish, on: model.changes);
    guard(
      id: 'non-blank',
      word: NotesCommand.add,
      check: (call) =>
          call.params.text.trim().isEmpty ? 'Write a note first' : null,
    );
  }

  final Notebook model;

  void _publish() => all.set(model.snapshot);

  @override
  void add({required String text}) {
    final clean = text.trim();
    final id = model.append(clean);
    _publish();
    added.say(id: id, text: clean);
  }

  @override
  Stream<Note> search({String text = ''}) => Stream.fromIterable(
    model.snapshot.where((note) => note.text.contains(text)),
  );
}
