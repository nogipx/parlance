/// Portable capture and replay, with file recorders on native platforms.
library;

export 'src/io.dart' if (dart.library.js_interop) 'journal.dart';
