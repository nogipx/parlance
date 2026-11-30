import 'dart:convert';
import 'dart:io';
import 'dart:math';

String newMcpSecret() {
  final random = Random.secure();
  return base64UrlEncode(List.generate(32, (_) => random.nextInt(256)));
}

/// The desktop app and CLI share one private bearer credential per user.
Future<String> localMcpToken(Directory directory) async {
  final mkdir = await Process.run('/bin/mkdir', [
    '-p',
    '-m',
    '700',
    directory.path,
  ]);
  if (mkdir.exitCode != 0) {
    throw FileSystemException(
      'Cannot create private MCP directory',
      directory.path,
    );
  }
  final file = File('${directory.path}/mcp-token');
  if (!await file.exists()) {
    // Hard link publishes a complete, private token without replacing the
    // winner if another Console starts at the same time.
    final temporary = await directory.createTemp('mcp-token-');
    try {
      final candidate = File('${temporary.path}/token');
      await candidate.writeAsString('${newMcpSecret()}\n', flush: true);
      final mode = await Process.run('/bin/chmod', ['600', candidate.path]);
      if (mode.exitCode != 0) {
        throw FileSystemException('Cannot protect token', candidate.path);
      }
      final link = await Process.run('/bin/ln', [candidate.path, file.path]);
      if (link.exitCode != 0 && !await file.exists()) {
        throw FileSystemException('Cannot publish token', file.path);
      }
    } finally {
      await temporary.delete(recursive: true);
    }
  }
  final token = (await file.readAsString()).trim();
  if (!RegExp(r'^[A-Za-z0-9_-]{43}=$').hasMatch(token)) {
    throw FileSystemException('Invalid Parlance MCP token', file.path);
  }
  return token;
}
