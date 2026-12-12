# Field Notes

[Follow the tutorial](../../website/pages/fieldnotes.md) for a Flutter notebook,
an independent pin board and a Links rule. All notes live in memory.

Run `fvm flutter pub get` at the repository root, then run these commands here.

```bash
fvm flutter test
fvm dart run bin/trace.dart
fvm flutter run -d chrome
```

[Follow automatic validation](../../website/pages/validation.md), [serve two versions](../../website/pages/versioning.md),
[compare release schemas](../../website/pages/releases.md)
or [reproduce an incompatible owner](../../website/pages/mismatches.md).
Regenerate local words and the test fixture with `fvm dart run build_runner build`.
