import 'package:flutter_test/flutter_test.dart';
import 'package:cbt_master/main.dart';

void main() {
  testWidgets('CBT Master smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const CbtMasterApp());
  });
}