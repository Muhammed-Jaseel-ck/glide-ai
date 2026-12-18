import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:mobile/main.dart';

void main() {
  testWidgets(
      'Glide AI controls, Server Settings dialog, and Code Help modal render cleanly',
      (WidgetTester tester) async {
    await tester.pumpWidget(const GlideApp());

    expect(find.text('Glide AI'), findsOneWidget);
    expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
    expect(find.text('Stop Speaking'), findsOneWidget);
    expect(find.text('Read Doc'), findsOneWidget);
    expect(find.text('Scene'), findsOneWidget);
    expect(find.text('Read Text'), findsOneWidget);
    expect(find.text('Code Help'), findsOneWidget);
    expect(find.text('Tap to Talk'), findsOneWidget);
    expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    // Open Server Settings dialog
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Backend Server URL'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Open Code Help sheet
    await tester.tap(find.text('Code Help'));
    await tester.pumpAndSettle();
    expect(find.text('Coding Copilot'), findsOneWidget);
    expect(find.text('Analyze Code'), findsOneWidget);
  });
}
