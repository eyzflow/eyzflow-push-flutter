import 'package:eyzflow_push_example/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the set-up form', (tester) async {
    await tester.pumpWidget(const ExampleApp());
    expect(find.text('EYZFlow Push example'), findsOneWidget);
    expect(find.text('Set up'), findsOneWidget);
    expect(find.text('Turn on notifications'), findsOneWidget);
  });
}
