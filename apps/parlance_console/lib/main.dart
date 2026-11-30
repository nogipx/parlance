import 'package:material_ui/material_ui.dart';

import 'src/console/client.dart';
import 'src/console/live.dart';
import 'src/console/transport_web.dart'
    if (dart.library.io) 'src/console/transport_io.dart';
import 'src/home.dart';
import 'src/remote.dart';
import 'src/viewer.dart';

/// The macOS window opens its local collector. The browser opens journals.
void main() {
  final viewer = Viewer();
  runApp(_ConsoleWindow(viewer: viewer));
  if (Uri.base.queryParameters['journal'] case final url?) {
    loadFrom(viewer, Uri.base.resolve(url));
  }
}

class _ConsoleWindow extends StatefulWidget {
  const _ConsoleWindow({required this.viewer});
  final Viewer viewer;

  @override
  State<_ConsoleWindow> createState() => _ConsoleWindowState();
}

class _ConsoleWindowState extends State<_ConsoleWindow> {
  late Future<ConsoleClient?> _connection = connectWindow();

  @override
  Widget build(BuildContext context) => FutureBuilder<ConsoleClient?>(
    future: _connection,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.done &&
          !snapshot.hasError) {
        return ParlanceConsoleApp(viewer: widget.viewer, client: snapshot.data);
      }
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: snapshot.hasError
                ? AlertDialog(
                    title: const Text('Could not start the collector'),
                    content: SelectableText('${snapshot.error}'),
                    actions: [
                      TextButton(
                        onPressed: () =>
                            setState(() => _connection = Future.value(null)),
                        child: const Text('Open journals'),
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _connection = connectWindow()),
                        child: const Text('Retry'),
                      ),
                    ],
                  )
                : const CircularProgressIndicator(),
          ),
        ),
      );
    },
  );
}

/// Live host diagnostics and offline journal playback.
class ParlanceConsoleApp extends StatelessWidget {
  const ParlanceConsoleApp({super.key, required this.viewer, this.client});

  final Viewer viewer;
  final ConsoleClient? client;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Parlance Console',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xFF4C9AFF),
        brightness: Brightness.dark,
      ),
      visualDensity: VisualDensity.compact,
    ),
    home: client == null
        ? Home(viewer: viewer)
        : LiveConsole(viewer: viewer, client: client!),
  );
}
