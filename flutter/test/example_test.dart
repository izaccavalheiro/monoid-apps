import 'package:flutter_test/flutter_test.dart';

import '../example/main.dart';

void main() => testWidgets('the example opens an order, buys and goes back', (tester) async {
      await tester.pumpWidget(const ExampleApp());
      await tester.tap(find.text('Open an order'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Buy'));
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open an order'), findsOneWidget);
    });
