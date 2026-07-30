import 'package:flutter_test/flutter_test.dart';
import 'package:cycle_scope/main.dart';

void main() {
  testWidgets('CycleScopeApp widget smoke test', (WidgetTester tester) async {
    // Build CycleScopeApp and trigger a frame.
    await tester.pumpWidget(const CycleScopeApp());

    // Verify that the title and BLE Status cards are present
    expect(find.text('CycleScope'), findsOneWidget);
    expect(find.text('Speed Telemetry'), findsOneWidget);
  });
}
