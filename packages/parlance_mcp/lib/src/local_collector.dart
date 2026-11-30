import 'dart:io';

import 'collector.dart';
import 'http_client.dart';
import 'http_server.dart';
import 'mcp_access.dart';

/// Reuses a local collector or owns the one started for this window.
final class LocalCollector {
  LocalCollector._(this.client, this._owned);
  final McpHttpClient client;
  final Collector? _owned;

  static Future<LocalCollector> open(
    Directory directory, {
    int port = 9500,
    int mcpPort = defaultMcpPort,
  }) async {
    final token = await localMcpToken(directory);
    Future<McpHttpClient> connect(int port) async {
      final client = McpHttpClient(Uri.http('127.0.0.1:$port', '/mcp'), token);
      try {
        await client.initialize();
        return client;
      } catch (_) {
        await client.close();
        rethrow;
      }
    }

    if (mcpPort != 0) {
      try {
        return LocalCollector._(await connect(mcpPort), null);
      } on SocketException {
        // No agent listener yet.
      }
    }
    final owner = Collector(
      token: token,
      bind: '127.0.0.1',
      port: port,
      mcpPort: mcpPort,
    );
    try {
      await owner.start();
      return LocalCollector._(await connect(owner.agents.endpoint.port), owner);
    } catch (error, stack) {
      await owner.stop();
      if (mcpPort != 0 && error is SocketException) {
        for (var i = 0; i < 10; i++) {
          try {
            return LocalCollector._(await connect(mcpPort), null);
          } on SocketException {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<void> close() async {
    try {
      await client.close();
    } finally {
      await _owned?.stop();
    }
  }
}
