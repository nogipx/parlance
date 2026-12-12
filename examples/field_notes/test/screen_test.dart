import 'package:field_notes/main.dart';
import 'package:field_notes/session.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('auto-pin can stop and resume without replaying missed notes', (
    tester,
  ) async {
    final session = await Session.open();
    await tester.pumpWidget(FieldNotes(session: session));
    await tester.pumpAndSettle();
    final toggle = find.text('Auto-pin new notes');
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(session.autoPin, isFalse);
    await tester.enterText(find.byType(TextField).first, 'Unpinned');
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    expect(find.text('Latest'), findsOneWidget);
    expect(find.byIcon(Icons.push_pin), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(session.autoPin, isTrue);
    expect(session.pins.pinned.value, '');
    await tester.enterText(find.byType(TextField).first, 'Pinned');
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    expect(session.pins.pinned.value, 'n2');
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('a refusal keeps the draft and a successful save clears it', (
    tester,
  ) async {
    final session = await Session.open();
    await tester.pumpWidget(FieldNotes(session: session));
    await tester.pumpAndSettle();
    final input = find.byType(TextField).first;
    await tester.enterText(input, '   ');
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '   ');
    expect(find.textContaining('Write a note first'), findsOneWidget);
    await tester.enterText(input, 'River crossing');
    await tester.tap(find.text('Add note'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '');
    expect(find.text('River crossing'), findsOneWidget);
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    await tester.tap(find.text('Clear pin'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.push_pin), findsNothing);
    await tester.tap(find.byTooltip('Pin note'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.push_pin), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
