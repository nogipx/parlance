import 'dart:convert';
import 'dart:io';

import 'package:field_notes/board_words.dart';
import 'package:notes_words/notes_words.dart';
import 'package:parlance/app.dart';

void main(List<String> paths) {
  final candidate = schemaOf([
    ...NotesVocabulary.words,
    ...BoardVocabulary.words,
  ]);
  if (paths.isEmpty) {
    print(const JsonEncoder.withIndent('  ').convert(candidate));
    return;
  }
  final releases = {
    for (final path in paths)
      path: jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>,
  };
  final failures = breaksSince(releases, candidate);
  for (final entry in failures.entries) {
    for (final problem in entry.value) {
      stderr.writeln('${entry.key} — $problem');
    }
  }
  if (failures.isNotEmpty) exitCode = 1;
}
