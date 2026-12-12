import 'package:parlance/tools.dart';

import 'model.dart';

/// Validate the part of a JSON rule visible in the participant's catalog.
/// A word that is offline can still arrive later. The host checks every call.
final class RuleCatalog {
  RuleCatalog(Map<String, Object?> catalog) {
    for (final json in catalog['descriptors'] as List) {
      final word = Descriptor.fromJson(json);
      _words[word.name] = word;
    }
  }

  final _words = <String, Descriptor>{};

  Descriptor? _word(String name, WordRole role) {
    final word = _words[name];
    if (word != null && word.role != role) {
      throw FormatException(
        '$name is a ${word.role.name}, expected ${role.name}',
      );
    }
    return word;
  }

  void check(Link link) {
    for (final name in {...?link.only?.reads, ...?link.button?.lit?.reads}) {
      _word(name, WordRole.state);
    }
    for (final trigger in link.triggers) {
      final source = _payload(trigger);
      for (final step in link.steps.whereType<CallStep>()) {
        final command =
            _word(step.command, WordRole.command) as CommandDescriptor?;
        _check(step.params, command?.params, source, step.command);
      }
    }
  }

  ValueType<Object?>? _payload(Trigger trigger) {
    switch (trigger) {
      case FactTrigger(:final fact, :final where):
        final d = _word(fact, WordRole.fact) as FactDescriptor?;
        for (final path in where.tests.keys) {
          _at(d?.type, path);
        }
        return d?.type;
      case StateTrigger(:final state, :final key):
        final d = _word(state, WordRole.state) as StateDescriptor?;
        if (d == null) return null;
        if ((key == null) != (d.key == null)) {
          throw FormatException('$state: incorrect key');
        }
        return RecordType({
          'state': const Field(TextType()),
          if (key != null) 'key': const Field(TextType()),
          'value': Field(d.type),
          'previous': Field(d.type),
        });
      case EveryTrigger() || ButtonTrigger():
        return const RecordType({});
      case ExtensionTrigger():
        // An extension may turn the original event into arbitrary data.
        return null;
    }
  }

  ValueType<Object?>? _at(ValueType<Object?>? type, String path) {
    if (path.isEmpty) return type;
    for (final part in path.split('.')) {
      if (type is NullableType) type = type.of;
      switch (type) {
        case RecordType(:final fields) when fields.containsKey(part):
          type = fields[part]!.type;
        case ListType(:final item) when (int.tryParse(part) ?? -1) >= 0:
          type = item;
        case MapType(:final value):
          type = value;
        case null || AnyType() || UnknownType() || UnionType():
          return null;
        default:
          throw FormatException('Unknown trigger path $path');
      }
    }
    return type;
  }

  void _check(
    Object? value,
    ValueType<Object?>? target,
    ValueType<Object?>? source,
    String path,
  ) {
    if (target is NullableType && value != null && value is! String) {
      target = target.of;
    }
    if (value is String &&
        (value == r'$trigger' || value.startsWith(r'$trigger.'))) {
      final from = _at(source, value == r'$trigger' ? '' : value.substring(9));
      if (target == null ||
          from == null ||
          from is AnyType ||
          target is AnyType) {
        return;
      }
      // Use the same writer-to-reader checks as a command schema upgrade.
      if (!keepsPromises(
        {'is': 'command', 'params': from.toJson()},
        {'is': 'command', 'params': target.toJson()},
      )) {
        throw FormatException('$path cannot receive $value');
      }
    } else if (value is Map) {
      if (target != null &&
          target is! RecordType &&
          target is! MapType &&
          target is! UnionType &&
          target is! AnyType &&
          target is! UnknownType) {
        throw FormatException('$path cannot receive an object');
      }
      if (target is RecordType) {
        for (final e in target.fields.entries) {
          if (!e.value.optional && !value.containsKey(e.key)) {
            throw FormatException('$path.${e.key} is required');
          }
        }
      }
      for (final e in value.entries) {
        if (target is RecordType && !target.fields.containsKey(e.key)) {
          throw FormatException('Unknown parameter $path.${e.key}');
        }
        final field = switch (target) {
          RecordType(:final fields) => fields[e.key]?.type,
          MapType(:final value) => value,
          _ => null,
        };
        _check(e.value, field, source, '$path.${e.key}');
      }
    } else if (value is List) {
      if (target != null &&
          target is! ListType &&
          target is! AnyType &&
          target is! UnknownType) {
        throw FormatException('$path cannot receive a list');
      }
      for (final (i, element) in value.indexed) {
        _check(
          element,
          target is ListType ? target.item : null,
          source,
          '$path.$i',
        );
      }
    } else {
      try {
        target?.check(value, path);
      } on TypeMismatch catch (e) {
        throw FormatException(e.toString());
      }
    }
  }
}
