/// A journal read back (parlance SPEC §9.3), wherever its lines came
/// from: a conversation, the one a message is in, how a message came
/// about, a conversation as a tree, what one word started, a trace, the
/// links there are. No `dart:io`: it runs in a browser too.
library;

export 'src/journal.dart';
export 'src/tree.dart';

export 'src/capture.dart'
    show JournalCapture, CaptureStats, MemoryJournal, JournalSnapshot;
export 'src/batch.dart';
