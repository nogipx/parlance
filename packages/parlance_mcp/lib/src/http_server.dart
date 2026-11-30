import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mcp_access.dart';
import 'protocol.dart';

const defaultMcpPort = 9501;
const _sessionHeader = 'Mcp-Session-Id';
const _versionHeader = 'MCP-Protocol-Version';
const catalogHeader = 'Parlance-Catalog-Revision';

/// Agent traffic always stays on its own loopback listener. Host ingress may
/// be forwarded over Wi-Fi and must never forward agent tool calls.
final class McpHttpServer {
  McpHttpServer({
    required this.port,
    required this.token,
    required this.tools,
    this.instructions,
  });
  final int port;
  final String token;
  final FutureOr<List<McpTool>> Function() tools;
  final String? instructions;
  final _sessions = <String, _Peer>{};
  HttpServer? _server;
  Timer? _sweep;
  int _revision = 0;

  Uri get endpoint => Uri.http('127.0.0.1:${_server!.port}', '/mcp');

  Future<void> start() async {
    final server = _server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      port,
    );
    server.listen(_serve);
    _sweep = Timer.periodic(const Duration(seconds: 30), (_) {
      final cutoff = DateTime.now().subtract(const Duration(hours: 1));
      for (final entry in _sessions.entries.toList()) {
        final peer = entry.value;
        if (peer.events != null) {
          peer.write(': keepalive\n\n');
        } else if (peer.active == 0 && peer.lastSeen.isBefore(cutoff)) {
          _sessions.remove(entry.key);
          peer.close();
        }
      }
    });
  }

  void toolsChanged() {
    _revision++;
    for (final peer in _sessions.values) {
      peer.session.toolsChanged();
    }
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    try {
      final authority = req.headers.value(HttpHeaders.hostHeader);
      final localHosts = {endpoint.authority, 'localhost:${endpoint.port}'};
      final origin = req.headers.value('origin');
      if (!localHosts.contains(authority) ||
          (origin != null &&
              !localHosts.any((host) => origin == 'http://$host'))) {
        res.statusCode = HttpStatus.forbidden;
        return;
      }
      if (req.uri.path != '/mcp') {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      if (req.headers.value(HttpHeaders.authorizationHeader) !=
          'Bearer $token') {
        res.statusCode = HttpStatus.unauthorized;
        res.headers.set(
          HttpHeaders.wwwAuthenticateHeader,
          'Bearer realm="Parlance"',
        );
        return;
      }
      final version = req.headers.value(_versionHeader);
      if (version != null && version != McpSession.protocolVersion) {
        res.statusCode = HttpStatus.badRequest;
        return;
      }
      final id = req.headers.value(_sessionHeader);
      var peer = _sessions[id];
      if (id != null && peer == null) {
        res.statusCode = HttpStatus.notFound;
        return;
      }
      peer?.lastSeen = DateTime.now();
      res.headers.set(catalogHeader, _revision);
      switch (req.method) {
        case 'GET':
          if (peer == null) {
            res.statusCode = HttpStatus.badRequest;
            return;
          }
          if (!(req.headers.value('accept') ?? '').contains(
            'text/event-stream',
          )) {
            res.statusCode = HttpStatus.notAcceptable;
            return;
          }
          peer.listen(res);
          await res.done;
        case 'DELETE':
          if (peer == null) {
            res.statusCode = HttpStatus.badRequest;
            return;
          }
          _sessions.remove(id);
          peer.close();
          res.statusCode = HttpStatus.noContent;
        case 'POST':
          if (req.headers.contentType?.mimeType != 'application/json') {
            res.statusCode = HttpStatus.unsupportedMediaType;
            return;
          }
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in req) {
            if (bytes.length + chunk.length > 1024 * 1024) {
              res.statusCode = HttpStatus.requestEntityTooLarge;
              return;
            }
            bytes.add(chunk);
          }
          final message = jsonDecode(utf8.decode(bytes.takeBytes()));
          if (message is! Map<String, dynamic> ||
              message['jsonrpc'] != '2.0' ||
              message['method'] is! String ||
              (message['params'] != null && message['params'] is! Map)) {
            res.statusCode = HttpStatus.badRequest;
            return;
          }
          if (message['method'] == 'initialize' &&
              message['id'] != null &&
              peer == null) {
            final newId = newMcpSecret();
            peer = _sessions[newId] = _Peer(tools, instructions);
            res.headers.set(_sessionHeader, newId);
          }
          if (peer == null) {
            res.statusCode = HttpStatus.badRequest;
            return;
          }
          peer.active++;
          try {
            final reply = await peer.session.handle(message);
            if (reply == null) {
              res.statusCode = HttpStatus.accepted;
            } else {
              res.headers.contentType = ContentType.json;
              res.write(jsonEncode(reply));
            }
          } finally {
            peer.active--;
          }
        default:
          res.headers.set('Allow', 'GET, POST, DELETE');
          res.statusCode = HttpStatus.methodNotAllowed;
      }
    } on FormatException {
      res.statusCode = HttpStatus.badRequest;
    } on IOException {
      // A client may close its stream or request before a reply is ready.
    } catch (_) {
      if (req.method != 'GET') res.statusCode = HttpStatus.internalServerError;
    } finally {
      try {
        await res.close();
      } on IOException {
        // Peer already left.
      }
    }
  }

  Future<void> stop() async {
    _sweep?.cancel();
    for (final peer in _sessions.values) {
      peer.close();
    }
    _sessions.clear();
    await _server?.close(force: true);
  }
}

final class _Peer {
  _Peer(FutureOr<List<McpTool>> Function() tools, String? instructions) {
    session = McpSession.http(
      tools: tools,
      instructions: instructions,
      output: _notify,
    );
  }
  late final McpSession session;
  HttpResponse? events;
  DateTime lastSeen = DateTime.now();
  int active = 0;

  void listen(HttpResponse response) {
    final previous = events;
    if (previous != null) unawaited(previous.close().catchError((Object _) {}));
    events = response;
    response.headers.contentType = ContentType('text', 'event-stream');
    response.headers.set('Cache-Control', 'no-cache');
    response.bufferOutput = false;
    write(': connected\n\n');
    unawaited(
      response.done.then<void>((_) {}, onError: (Object _) {}).whenComplete(() {
        if (identical(events, response)) events = null;
      }),
    );
  }

  void write(String event) {
    try {
      events?.write(event);
    } on StateError {
      events = null;
    }
  }

  void _notify(String line) => write('event: message\ndata: $line\n\n');

  void close() {
    final activeStream = events;
    events = null;
    if (activeStream != null) {
      unawaited(activeStream.close().catchError((Object _) {}));
    }
    unawaited(session.close());
  }
}
