// Minimal smoke test (Firebase başlatma tələb etmir).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Job Auto-Flow adi smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: Text('Job Auto-Flow')));
    expect(find.text('Job Auto-Flow'), findsOneWidget);
  });
}
