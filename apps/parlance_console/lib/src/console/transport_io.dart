import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:parlance_mcp/io.dart';

import 'client.dart';
import 'collector_wifi.dart';

Future<ConsoleClient?> connectWindow() async {
  if (!Platform.isMacOS) return null;
  final home = await const MethodChannel('parlance/paths')
      .invokeMethod<String>('homeDirectory');
  if (home == null || home.isEmpty) {
    throw StateError('Cannot locate your home directory');
  }
  final directory = Directory('$home/.parlance');
  final collector = await LocalCollector.open(directory);
  // Finder's app uses a leaf certificate. The signing CA stays outside it.
  final wifi = ConsoleWifi(directory, canIssueCertificate: false);
  try {
    await wifi.restore();
    return _NativeConsole(collector, wifi);
  } catch (_) {
    await wifi.close();
    await collector.close();
    rethrow;
  }
}

final class _NativeConsole extends ConsoleClient {
  _NativeConsole(this._collector, this._wifi) {
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await _shutdown();
        return AppExitResponse.exit;
      },
    );
  }

  final LocalCollector _collector;
  final ConsoleWifi _wifi;
  late final AppLifecycleListener _lifecycle;
  Future<void>? _closing;

  @override
  int get catalogRevision => _collector.client.catalogRevision;

  @override
  Future<void> initialize() => _collector.client.initialize();

  @override
  Future<Map<String, dynamic>> request(
    String method, [
    Map<String, Object?>? params,
  ]) async {
    final reply = await _collector.client.request(method, params);
    if (reply['error'] case final Map<String, dynamic> error) {
      throw StateError(error['message'].toString());
    }
    return reply['result'] as Map<String, dynamic>;
  }

  @override
  Future<Map<String, dynamic>> wifi([bool? enabled]) async {
    if (enabled != null) await _wifi.setEnabled(enabled);
    return _wifi.status;
  }

  Future<void> _shutdown() => _closing ??= _release();

  Future<void> _release() async {
    super.close();
    _lifecycle.dispose();
    try {
      await _wifi.close();
    } finally {
      await _collector.close();
    }
  }

  @override
  void close() => unawaited(_shutdown());
}
