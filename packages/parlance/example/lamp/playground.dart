import 'dart:convert';
import 'dart:js_interop';

import 'package:parlance/app.dart';
import 'package:parlance/tools.dart';
import 'package:rpc_dart/rpc_dart.dart';

import 'lamp.dart';
import 'main.dart' show KitchenLamp;

@JS('lampUI.state')
external void _state(bool value);

@JS('lampUI.entry')
external void _entry(
  int number,
  String kind,
  String word,
  String by,
  String detail,
);

@JS('lampUI.ready')
external void _ready(JSFunction run);

@JS('lampUI.failure')
external void _failure(String message);

String _result(CallResult<Object?> result) => switch (result) {
  CallDone() => 'done',
  CallRefused(:final code, :final why) => '${code.name} · $why',
  _ => result.toString(),
};

Future<void> main() async {
  try {
    await _start();
  } catch (error) {
    _failure(error.toString());
  }
}

// A single host lives for the lifetime of this page. Reloading starts fresh.
Future<void> _start() async {
  final host = Host();
  const kitchen = Principal('room', 'kitchen');
  final command = WordAddress(kitchen, LampCommand.setPower.name);
  host.participant(kitchen, owners: [KitchenLamp()]);
  final ann = host.participant(const Principal('resident', 'ann'));
  final local = ILampClient(participant: ann, target: kitchen);
  local.on.changes.listen((value) {
    if (value != null) _state(value);
  });
  host.registry.journal.listen((entry) {
    final detail = switch (entry) {
      JournalStart(:final call) => jsonEncode(call.params),
      JournalEnd(:final call) => _result(call.result),
      JournalWrite(:final change) => jsonEncode(change.value),
      JournalDiagnostic(:final event) => event.toString(),
      _ => '',
    };
    _entry(entry.n, entry.kind, entry.word, entry.cause.by.toString(), detail);
  });

  // The overview uses just the local participant. Open RPC on first use.
  IRemoteParticipant? guest;
  Future<IRemoteParticipant> joinGuest() async {
    final (a, b) = RpcChannelTransport.pair();
    final server = RpcPeerEndpoint(transport: a);
    host.serve(const Principal('guest', 'bob'), server);
    server.start();
    final endpoint = RpcPeerEndpoint(transport: b)..start();
    return Host.joinEndpoint(endpoint);
  }

  Future<JSString> run(
    bool remote,
    bool restricted,
    String action,
    String input,
  ) async {
    try {
      if (restricted) {
        host.setAccess(
          address: command,
          access: WordAccess(callers: Callers.only(['resident'])),
        );
      } else {
        host.clearAccess(address: command);
      }
      final participant = remote ? (guest ??= await joinGuest()) : ann;
      final client = remote
          ? ILampClient(participant: participant, target: kitchen)
          : local;
      await participant.settle();
      if (action == 'status') {
        return client.status(LampCommand.setPower).toString().toJS;
      }
      if (action == 'toggle') {
        await client.setPower(enabled: !local.on.value!);
        await ann.settle();
        return 'done'.toJS;
      }
      final params = jsonDecode(input);
      if (params is! Map<String, Object?>) return 'Expected a JSON object'.toJS;
      final result = await participant.raw.call(command.toString(), params);
      await ann.settle();
      return _result(result).toJS;
    } on CallNotDone catch (error) {
      return _result(error.result).toJS;
    } catch (error) {
      return error.toString().toJS;
    }
  }

  await ann.settle();
  _ready(
    ((bool remote, bool restricted, String action, String input) => run(
      remote,
      restricted,
      action,
      input,
    ).toJS).toJS,
  );
}
