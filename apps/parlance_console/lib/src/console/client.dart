/// The live console reads diagnostics and manages its Wi-Fi listeners.
abstract base class ConsoleClient {
  bool closed = false;
  int get catalogRevision;
  Future<void> initialize();
  Future<Map<String, dynamic>> request(
    String method, [
    Map<String, Object?>? params,
  ]);
  Future<Map<String, dynamic>> wifi([bool? enabled]);
  Future<Map<String, dynamic>> call(
    String name, [
    Map<String, Object?> arguments = const {},
  ]) async {
    final result = await request('tools/call', {
      'name': name,
      'arguments': arguments,
    });
    if (result['isError'] == true) throw StateError(resultText(result));
    return result;
  }

  static String resultText(Map<String, dynamic> result) =>
      ((result['content'] as List<dynamic>).first
              as Map<String, dynamic>)['text']
          as String;

  void close() => closed = true;
}
