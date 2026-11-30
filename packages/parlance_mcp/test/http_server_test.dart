import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:parlance_mcp/src/http_server.dart';
import 'package:test/test.dart';

void main() {
  test(
    'local agent sessions authenticate and see catalog changes independently',
    () async {
      final server = McpHttpServer(
        port: 0,
        token: 'local-test',
        tools: () => [],
      );
      await server.start();
      addTearDown(server.stop);
      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      Future<HttpClientResponse> send(
        String method, {
        String? token = 'local-test',
        String? session,
        String? origin,
      }) async {
        final req = await http.openUrl(method, server.endpoint);
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        if (origin != null) req.headers.set('Origin', origin);
        if (session != null) req.headers.set('Mcp-Session-Id', session);
        req.headers.set('Accept', 'application/json, text/event-stream');
        if (method == 'POST') {
          req.headers.contentType = ContentType.json;
          req.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': 1,
              'method': session == null ? 'initialize' : 'ping',
            }),
          );
        }
        return req.close();
      }

      final unauthenticated = await send('POST', token: null);
      expect(unauthenticated.statusCode, HttpStatus.unauthorized);
      await unauthenticated.drain<void>();
      final foreign = await send('POST', origin: 'https://other.example');
      expect(foreign.statusCode, HttpStatus.forbidden);
      await foreign.drain<void>();
      Future<String> initialize() async {
        final res = await send('POST');
        expect(res.statusCode, 200);
        await res.drain<void>();
        return res.headers.value('Mcp-Session-Id')!;
      }

      final first = await initialize();
      final second = await initialize();
      expect(first, isNot(second));
      final events = await send(
        'GET',
        session: first,
      ).timeout(const Duration(seconds: 3));
      expect(events.headers.contentType?.mimeType, 'text/event-stream');
      final lines = StreamIterator(
        events.transform(utf8.decoder).transform(const LineSplitter()),
      );
      addTearDown(lines.cancel);
      server.toolsChanged();
      while (await lines.moveNext().timeout(const Duration(seconds: 3))) {
        if (lines.current.startsWith('data: ')) break;
      }
      expect(
        jsonDecode(lines.current.substring(6))['method'],
        'notifications/tools/list_changed',
      );
      final ended = await send('DELETE', session: first);
      expect(ended.statusCode, HttpStatus.noContent);
      await ended.drain<void>();
      final missing = await send('POST', session: first);
      expect(missing.statusCode, HttpStatus.notFound);
      await missing.drain<void>();
      final remaining = await send('POST', session: second);
      expect(remaining.statusCode, 200);
      expect(
        jsonDecode(await remaining.transform(utf8.decoder).join())['result'],
        isEmpty,
      );
    },
  );
}
