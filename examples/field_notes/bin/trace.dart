import 'dart:io';

import 'package:field_notes/board_words.dart';
import 'package:field_notes/session.dart';
import 'package:parlance/app.dart';
import 'package:parlance/tools.dart' show HostRegistry;
import 'package:parlance_journal/parlance_journal.dart';
import 'package:parlance_mcp/collector_host.dart';
import 'package:rpc_dart/logger.dart';

Future<void> main(List<String> args) async {
  final logs = LogController(outputs: []);
  final session = await Session.open(log: logs.scope('notes'));
  final host = session.host;
  final directory = await Directory.systemTemp.createTemp('field-notes-');
  final writer = JournalWriter(
    host.registry.journal,
    dir: directory,
    payloads: false,
  );
  CollectorHost? collector;
  try {
    final changed = session.pins.pinned.changes.firstWhere((id) => id == 'n1');
    await session.notes.add(text: 'Map the river path');
    await changed.timeout(const Duration(seconds: 5));
    final address = WordAddress(board, BoardState.pinned.name);
    final why = host.registry.explain(address.toString());
    for (final entry in why.trail) {
      print('${entry.kind} ${entry.word} by ${entry.cause.by}');
    }
    if (args.contains('--console')) {
      const inspector = Principal('diagnostics');
      host.setParticipantAccess(inspector, allowed: {address: WordRole.state});
      collector = CollectorHost(
        host: host,
        principal: inspector,
        logs: logs,
        app: 'Field Notes',
        device: 'Dart VM',
        address: Uri.parse('ws://127.0.0.1:9500'),
      );
      print('Inspect $address in Console. Press Enter to close.');
      await stdin.first;
    }
  } finally {
    await collector?.close();
    await writer.close();
    await session.close();
    logs.dispose();
  }
  if (writer.writeErrors != 0) throw StateError('Journal write failed');
  print(
    'Recorded ${JournalReader(directory).entries().length} entries in ${directory.path}',
  );
}
