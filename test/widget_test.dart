import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size;
import 'package:screen_rec/main.dart';

void main() {
  testWidgets('shows recorder controls', (tester) async {
    await tester.binding.setSurfaceSize(const Size(334, 530));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ScreenRecApp());
    expect(find.text('FreeRec'), findsOneWidget);
    expect(find.text('Record'), findsOneWidget);
    expect(find.text('Screenshot'), findsOneWidget);
    expect(find.text('Area'), findsOneWidget);
    expect(find.text('Window'), findsOneWidget);
    expect(find.text('Full Screen'), findsOneWidget);
    expect(find.text('Microphone'), findsOneWidget);
    await tester.tap(find.text('Screenshot'));
    await tester.pumpAndSettle();
    expect(find.text('Microphone'), findsNothing);
    expect(find.text('Unlimited local captures'), findsOneWidget);
  });
}
