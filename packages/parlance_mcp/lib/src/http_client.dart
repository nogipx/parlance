import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'http_server.dart';
import 'protocol.dart';

/// The native Console's connection to a local Streamable HTTP collector.
final class McpHttpClient {
  McpHttpClient(this.endpoint, this._token);
  final Uri endpoint;
  final String _token;
  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..findProxy = (_) => 'DIRECT';
  String? _session;
  Future<void>? _handshake;
  int _next = 0;
  int catalogRevision = 0;

  Future<void> initialize() {
    if (_session != null) return Future.value();
    return _handshake ??= _initialize().whenComplete(() => _handshake = null);
  }

  Future<void> _initialize() async {
    final start = await _post('initialize', {
      'protocolVersion': McpSession.protocolVersion,
      'clientInfo': {'name': 'Parlance Console', 'version': '0.1.0'},
      'capabilities': <String, Object?>{},
    });
    final result = start.body?['result'];
    final session = start.session;
    if (result is! Map ||
        result['serverInfo']?['name'] != 'parlance' ||
        result['protocolVersion'] != McpSession.protocolVersion ||
        session == null) {
      throw HttpException('Expected a Parlance collector at $endpoint');
    }
    await _post(
      'notifications/initialized',
      null,
      session: session,
      notification: true,
    );
    _session = session;
  }

  Future<Map<String, dynamic>> request(
    String method, [
    Map<String, Object?>? params,
  ]) async {
    await initialize();
    final session = _session!;
    var reply = await _post(method, params, session: session);
    // A missing session was rejected before dispatch. An interrupted tool
    // call on a dropped connection must never be replayed.
    if (reply.status == HttpStatus.notFound) {
      if (_session == session) _session = null;
      await initialize();
      reply = await _post(method, params, session: _session!);
    }
    final body = reply.body;
    if (body == null) {
      throw HttpException('Missing MCP response', uri: endpoint);
    }
    return body;
  }

  HttpClientRequest _headers(HttpClientRequest request, String? session) {
    request.followRedirects = false;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    request.headers.set('Accept', 'application/json, text/event-stream');
    if (session != null) {
      request.headers.set('Mcp-Session-Id', session);
      request.headers.set('MCP-Protocol-Version', McpSession.protocolVersion);
    }
    return request;
  }

  Future<({int status, String? session, Map<String, dynamic>? body})> _post(
    String method,
    Map<String, Object?>? params, {
    String? session,
    bool notification = false,
  }) async {
    final req = _headers(await _http.postUrl(endpoint), session);
    final id = notification ? null : ++_next;
    req.headers.contentType = ContentType.json;
    req.write(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': ?id,
        'method': method,
        'params': ?params,
      }),
    );
    final res = await req.close().timeout(const Duration(seconds: 30));
    final status = res.statusCode;
    final text = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 30));
    if (status != 200 && status != 202 && !(session != null && status == 404)) {
      throw HttpException('Parlance returned HTTP $status', uri: endpoint);
    }
    catalogRevision =
        int.tryParse(res.headers.value(catalogHeader) ?? '') ?? catalogRevision;
    final body = text.isEmpty ? null : jsonDecode(text) as Map<String, dynamic>;
    if (body != null && body['id'] != id) {
      throw const FormatException('Mismatched MCP response ID');
    }
    return (
      status: status,
      session: res.headers.value('Mcp-Session-Id'),
      body: body,
    );
  }

  Future<void> close() async {
    try {
      final session = _session;
      _session = null;
      if (session != null) {
        final req = _headers(await _http.deleteUrl(endpoint), session);
        await (await req.close().timeout(
          const Duration(seconds: 2),
        )).drain<void>();
      }
    } on IOException {
      // The collector may already have exited.
    } on TimeoutException {
      // Do not hold an exiting window open.
    } finally {
      _http.close(force: true);
    }
  }
}
