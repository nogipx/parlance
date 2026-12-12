import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'descriptors.dart';
import 'json.dart';
import 'words.dart';

// Stored schemas and live descriptors use the same compatibility rules
// (SPEC §§23.3, 6.5).

/// Returns the cached schema for [w], including its kind and value types.
Map<String, Object?> schemaOfWord(IWord w) => _schemas[w] ??= _schemaOf(w);

final Expando<Map<String, Object?>> _schemas = Expando();

/// [words] by name, each as [schemaOfWord] says it.
Map<String, Object?> schemasOf(Iterable<IWord> words) => {
  for (final w in words) w.name: schemaOfWord(w),
};

Map<String, Object?> _schemaOf(IWord w) => switch (w) {
  IStateWord(:final shape, :final key) => {
    'is': 'state',
    'type': shape.type.toJson(),
    'key': ?key,
  },
  ICommandWord(:final params, :final returns) => {
    'is': 'command',
    'params': params.type.toJson(),
    if (returns != null) 'returns': returns.type.toJson(),
  },
  IQueryWord(:final params, :final returns) => {
    'is': 'query',
    'params': params.type.toJson(),
    'returns': returns.type.toJson(),
  },
  IClientStreamWord(:final params, :final input, :final returns) => {
    'is': 'clientStream',
    'params': params.type.toJson(),
    'input': input.type.toJson(),
    'type': returns.type.toJson(),
  },
  IBidiStreamWord(:final params, :final input, :final shape) => {
    'is': 'bidiStream',
    'params': params.type.toJson(),
    'input': input.type.toJson(),
    'type': shape.type.toJson(),
  },
  IServerStreamWord(:final params, :final shape) => {
    'is': 'serverStream',
    'params': params.type.toJson(),
    'type': shape.type.toJson(),
  },
  IFactWord(:final shape) => {'is': 'fact', 'type': shape.type.toJson()},
  _ => throw ArgumentError('${w.name} is no word of a kind parlance knows'),
};

/// Encodes a word or vocabulary for comparison (SPEC §25.4).
/// Sorts keys and omits descriptive text that cannot affect compatibility.
String canonicalSchema(Object? schema) => jsonEncode(
  schema is Map && !schema.containsKey('is')
      ? {for (final k in _sorted(schema.keys)) k: _entry(schema[k])}
      : _entry(schema),
);

/// SHA-256 of [canonicalSchema] in hexadecimal (SPEC §25.4).
/// Different fingerprints still require a compatibility check.
String fingerprintOf(Object? schema) {
  if (schema is Map) return _prints[schema] ??= _print(schema);
  return _print(schema);
}

final Expando<String> _prints = Expando();

String _print(Object? schema) =>
    sha256.convert(utf8.encode(canonicalSchema(schema))).toString();

List<String> _sorted(Iterable<Object?> keys) =>
    [for (final k in keys) '$k']..sort();

/// What is not a type nor a field, its keys in order.
Object? _plain(Object? v) => switch (v) {
  Map() => {for (final k in _sorted(v.keys)) k: _plain(v[k])},
  List() => [for (final x in v) _plain(x)],
  _ => v,
};

Object? _entry(Object? e) {
  if (e is! Map) return _plain(e);
  return {
    for (final k in _sorted(e.keys))
      k: switch (k) {
        'type' || 'params' || 'returns' || 'input' => _type(e[k]),
        _ => _plain(e[k]),
      },
  };
}

Object? _type(Object? t) {
  if (t is! Map) return _plain(t);
  return {
    for (final k in _sorted(t.keys))
      if (k != 'descriptions')
        k: switch (k) {
          'item' || 'value' || 'of' => _type(t[k]),
          'fields' => {
            for (final f in _sorted(_map(t[k]).keys)) f: _field(_map(t[k])[f]),
          },
          'variants' => {
            for (final v in _sorted(_map(t[k]).keys)) v: _type(_map(t[k])[v]),
          },
          _ => _plain(t[k]),
        },
  };
}

Object? _field(Object? f) {
  if (f is! Map) return _plain(f);
  return {
    for (final k in _sorted(f.keys))
      if (k != 'description') k: k == 'type' ? _type(f[k]) : _plain(f[k]),
  };
}

/// What a word defined in the registry says of itself, as a schema entry
/// of [schemaOfWord]'s form.
Map<String, Object?> schemaOfDescriptor(Descriptor d) => switch (d) {
  StateDescriptor(:final type, :final key) => {
    'is': 'state',
    'type': type.toJson(),
    'key': ?key,
  },
  CommandDescriptor(:final params, :final returns) => {
    'is': 'command',
    'params': params.toJson(),
    if (returns != null) 'returns': returns.toJson(),
  },
  QueryDescriptor(:final params, :final returns) => {
    'is': 'query',
    'params': params.toJson(),
    if (returns != null) 'returns': returns.toJson(),
  },
  DataStreamDescriptor(:final params, :final type, :final kind, :final input) =>
    {
      'is': kind,
      if (input != null) 'input': input.toJson(),
      'params': params.toJson(),
      'type': type.toJson(),
    },
  FactDescriptor(:final type) => {'is': 'fact', 'type': type.toJson()},
};

/// How a live word can differ from its expected schema (SPEC §25.1).
enum BreakKind {
  /// The word kind or key changed.
  word,

  /// The reader cannot accept the writer's type.
  type,

  /// The writer permits values outside the reader's bounds.
  bound,

  /// A required field may be absent, or the registry rejects an extra field.
  field,

  /// The writer can produce an unknown enum value or variant.
  value,
}

/// A difference at [path] between the expected [was] and live [now] schemas.
/// A narrower bound, for example, affects only some values (SPEC §25.1).
final class WordBreak {
  /// Const constructor.
  const WordBreak(
    this.path,
    this.kind,
    this.was,
    this.now, {
    this.certain = true,
  });

  /// Where: dot-separated, into its schema entry (`params.note`).
  final String path;

  /// What kind of promise broke.
  final BreakKind kind;

  /// What the code was built against.
  final Object? was;

  /// What the word says now.
  final Object? now;

  /// True for unconditional breaks, false for those that depend on the value.
  final bool certain;

  /// Its JSON.
  Map<String, Object?> toJson() => {
    'path': path,
    'kind': kind.name,
    'was': was,
    'is': now,
    if (!certain) 'certain': false,
  };

  @override
  bool operator ==(Object other) =>
      other is WordBreak &&
      other.path == path &&
      other.kind == kind &&
      other.certain == certain &&
      jsonEquals(other.was, was) &&
      jsonEquals(other.now, now);

  @override
  int get hashCode => Object.hash(path, kind, certain);

  @override
  String toString() => '$path: was ${_said(was)}, is ${_said(now)}';
}

String _said(Object? v) => v == null ? 'nothing' : '$v';

/// Whether [a] and [b] say the same breaks, in the same order.
bool sameBreaks(List<WordBreak> a, List<WordBreak> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Whether [now] keeps every promise [before] made (SPEC §25.1): code
/// built against [before] works with [now].
bool keepsPromises(Object? before, Object? now) =>
    entryBreaks(before, now).isEmpty;

/// Compares [word] with [live] once per descriptor and word identity.
/// Replacing a descriptor lets its cached comparisons be collected.
List<WordBreak> wordBreaks(IWord word, Descriptor live) =>
    (_judged[live] ??= Map.identity())[word] ??= entryBreaks(
      schemaOfWord(word),
      schemaOfDescriptor(live),
    );

final Expando<Map<IWord, List<WordBreak>>> _judged = Expando();

/// Lists all incompatibilities between the [built] and [live] schemas (SPEC §25.1).
///
/// The live word must accept parameters and stream input from existing code.
/// Existing code must accept live state, facts, stream items and return values.
/// Generated readers skip extra fields while the registry rejects them.
List<WordBreak> entryBreaks(Object? built, Object? live) {
  final expected = _map(built);
  final current = _map(live);
  if (expected['is'] != current['is']) {
    return [WordBreak('is', BreakKind.word, expected['is'], current['is'])];
  }
  final breaks = <WordBreak>[];
  if (expected['key'] != current['key']) {
    breaks.add(
      WordBreak('key', BreakKind.word, expected['key'], current['key']),
    );
  }
  switch (expected['is']) {
    case 'serverStream' || 'clientStream' || 'bidiStream':
      final registry = _Judge.registryReads(breaks);
      if (expected['is'] != 'serverStream') {
        registry.read('input', current['input'], expected['input']);
      }
      registry.read('params', current['params'], expected['params']);
      _Judge.clientReads(
        breaks,
      ).read('type', expected['type'], current['type']);
    case 'state' || 'fact':
      _Judge.clientReads(
        breaks,
      ).read('type', expected['type'], current['type']);
    case 'command' || 'query':
      _Judge.registryReads(
        breaks,
      ).read('params', current['params'], expected['params']);
      final expectedReturn = expected['returns'];
      if (expectedReturn == null) break;
      final liveReturn = current['returns'];
      if (liveReturn != null) {
        _Judge.clientReads(breaks).read('returns', expectedReturn, liveReturn);
        break;
      }
      // A command without a return value answers null.
      final type = _map(expectedReturn)['type'];
      if (type != 'nullable' && type != 'any') {
        breaks.add(WordBreak('returns', BreakKind.type, type, null));
      }
  }
  return breaks;
}

Map<Object?, Object?> _map(Object? v) => v is Map ? v : const {};

/// Checks what a writer can produce against what its reader accepts.
final class _Judge {
  _Judge.clientReads(this.out) : builtReads = true;
  _Judge.registryReads(this.out) : builtReads = false;

  final List<WordBreak> out;

  /// True for values read by existing code, false for input to the registry.
  final bool builtReads;

  // Diagnostics always show the built schema first, even for command input.
  void _add(
    String path,
    BreakKind kind,
    Object? reader,
    Object? writer, {
    bool certain = true,
  }) => out.add(
    WordBreak(
      path,
      kind,
      builtReads ? reader : writer,
      builtReads ? writer : reader,
      certain: certain,
    ),
  );

  void read(String at, Object? readerSchema, Object? writerSchema) {
    final reader = _map(readerSchema);
    final writer = _map(writerSchema);
    final readerType = reader['type'];
    final writerType = writer['type'];
    if (readerType == 'any') return;
    if (writerType == 'nullable') {
      if (readerType == 'nullable') {
        return read('$at.of', reader['of'], writer['of']);
      }
      return _add('$at.type', BreakKind.type, readerType, writerType);
    }
    if (readerType == 'nullable') return read(at, reader['of'], writer);
    if (readerType != writerType && !_canWiden(readerType, writerType)) {
      return _add('$at.type', BreakKind.type, readerType, writerType);
    }
    switch (readerType) {
      case 'int' || 'num' || 'duration':
        _bound(at, 'min', _min(reader), _min(writer), atLeast: true);
        _bound(at, 'max', reader['max'], writer['max']);
      case 'text':
        _bound(at, 'maxLength', reader['maxLength'], writer['maxLength']);
      case 'enum':
        // Only generated readers can fall back to an unknown enum member.
        if (builtReads && reader['unknown'] != null) return;
        final known = {...?(reader['values'] as List?)};
        if ((writer['values'] as List? ?? const []).any(
          (v) => !known.contains(v),
        )) {
          _add(
            '$at.values',
            BreakKind.value,
            reader['values'],
            writer['values'],
            certain: false,
          );
        }
      case 'custom':
        if (reader['name'] != writer['name']) {
          _add('$at.name', BreakKind.type, reader['name'], writer['name']);
        }
      case 'list':
        _bound(at, 'maxItems', reader['maxItems'], writer['maxItems']);
        read('$at.item', reader['item'], writer['item']);
      case 'map':
        _bound(at, 'maxEntries', reader['maxEntries'], writer['maxEntries']);
        read('$at.value', reader['value'], writer['value']);
      case 'object':
        _fields(at, _map(reader['fields']), _map(writer['fields']));
      case 'oneOf':
        _variants(at, reader, writer);
    }
  }

  // Durations use integer milliseconds on the wire.
  static bool _canWiden(Object? reader, Object? writer) =>
      (reader == 'num' && (writer == 'int' || writer == 'duration')) ||
      (reader == 'int' && writer == 'duration');

  void _variants(
    String at,
    Map<Object?, Object?> reader,
    Map<Object?, Object?> writer,
  ) {
    if (reader['key'] != writer['key']) {
      return _add('$at.key', BreakKind.type, reader['key'], writer['key']);
    }
    final readerVariants = _map(reader['variants']);
    final writerVariants = _map(writer['variants']);
    if (writerVariants.keys.any((tag) => !readerVariants.containsKey(tag)) &&
        !(builtReads && reader['unknown'] == true)) {
      _add(
        '$at.variants',
        BreakKind.value,
        readerVariants.keys.toList(),
        writerVariants.keys.toList(),
        certain: false,
      );
    }
    for (final tag in writerVariants.keys) {
      if (readerVariants[tag] case final variant?) {
        _fields(
          '$at.variants.$tag',
          _map(_map(variant)['fields']),
          _map(_map(writerVariants[tag])['fields']),
        );
      }
    }
  }

  /// A duration is never below zero.
  static Object? _min(Map<Object?, Object?> t) =>
      t['min'] ?? (t['type'] == 'duration' ? 0 : null);

  /// Reports a bound if the writer can exceed the range accepted by the reader.
  void _bound(
    String at,
    String name,
    Object? readerLimit,
    Object? writerLimit, {
    bool atLeast = false,
  }) {
    if (readerLimit is! num) return;
    final within =
        writerLimit is num &&
        (atLeast ? writerLimit >= readerLimit : writerLimit <= readerLimit);
    if (!within) {
      _add(
        '$at.$name',
        BreakKind.bound,
        readerLimit,
        writerLimit,
        certain: false,
      );
    }
  }

  static String? _presence(Object? f) => switch (f) {
    null => null,
    final Map<Object?, Object?> m
        when m['optional'] == true || m['default'] != null =>
      'optional',
    _ => 'required',
  };

  void _fields(
    String at,
    Map<Object?, Object?> reader,
    Map<Object?, Object?> writer,
  ) {
    for (final MapEntry(key: name, value: readerField) in reader.entries) {
      final writerField = writer[name];
      final requiredByReader = _presence(readerField) == 'required';
      if (writerField == null) {
        if (requiredByReader) {
          _add('$at.fields.$name', BreakKind.field, 'required', null);
        }
        continue;
      }
      // A default supplies a value even if the writer omits the field.
      final mayBeAbsent =
          _presence(writerField) == 'optional' &&
          _map(writerField)['default'] == null;
      if (requiredByReader && mayBeAbsent) {
        _add(
          '$at.fields.$name',
          BreakKind.field,
          'required',
          'optional',
          certain: false,
        );
      }
      read(
        '$at.fields.$name.type',
        _map(readerField)['type'],
        _map(writerField)['type'],
      );
    }
    // Only the registry rejects extra fields.
    if (builtReads) return;
    for (final MapEntry(key: name, value: writerField) in writer.entries) {
      if (reader.containsKey(name)) continue;
      final presence = _presence(writerField);
      _add(
        '$at.fields.$name',
        BreakKind.field,
        null,
        presence,
        certain: presence == 'required',
      );
    }
  }
}
