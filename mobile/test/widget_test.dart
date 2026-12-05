import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:subha/main.dart';

void main() {
  testWidgets('SubhaApp boots cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: SubhaApp()));
    expect(find.byType(SubhaApp), findsOneWidget);
  });
}
