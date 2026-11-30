import 'dart:io';

/// Compatibility entry point for scripts that pass the native executable.
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Usage: dart run bin/console.dart <console executable>');
    exitCode = 64;
    return;
  }
  final window = await Process.start(
    args.single,
    [],
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await window.exitCode;
}
