import 'package:flutter_test/flutter_test.dart';
import 'package:inksync/src/app.dart';

void main() {
  testWidgets('abre o InkSync', (WidgetTester tester) async {
    await tester.pumpWidget(const InkSyncApp());

    expect(find.text('InkSync'), findsOneWidget);
  });
}
