@Tags(['process'])
@TestOn('mac-os || linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:parlance_mcp/io.dart';

void main() {
  test(
    'installed entry point serves diagnostics before any host connects',
    () async {
      final dir = Directory.systemTemp.createTempSync('pmcp');
      addTearDown(() => dir.deleteSync(recursive: true));
      final process = await Process.start(
        Platform.resolvedExecutable,
        ['run', 'bin/parlance_mcp.dart', '--mcp-port', '0', '--port', '0'],
        environment: {
          'HOME': dir.path,
          'PUB_CACHE':
              Platform.environment['PUB_CACHE'] ??
              '${Platform.environment['HOME']}/.pub-cache',
        },
      );
      addTearDown(process.kill);
      unawaited(process.stdout.drain<void>());
      final started = Completer<Uri>();
      process.stderr
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            (line) {
              final marker = ', MCP http://';
              if (line.startsWith('parlance-mcp: ') &&
                  line.contains(marker) &&
                  !started.isCompleted) {
                started.complete(Uri.parse(line.split(', MCP ').last));
              }
            },
            onDone: () {
              if (!started.isCompleted) {
                started.completeError(
                  StateError('collector exited before startup'),
                );
              }
            },
          );
      final endpoint = await started.future.timeout(
        const Duration(seconds: 20),
      );
      final token = await localMcpToken(Directory('${dir.path}/.parlance'));
      final client = McpHttpClient(endpoint, token);
      await client.initialize();
      final tools =
          (await client.request('tools/list'))['result']['tools'] as List;
      expect(
        tools.map((t) => (t as Map)['name']),
        containsAll(['hosts', 'rpc_log_sources', 'rpc_log_get_logs']),
      );
      await client.close();
      process.kill(ProcessSignal.sigterm);
      expect(await process.exitCode.timeout(const Duration(seconds: 10)), 0);
    },
  );
}
