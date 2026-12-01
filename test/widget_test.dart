import 'package:anchor_reader/app/app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('library shell renders P0 actions', (WidgetTester tester) async {
    await tester.pumpWidget(const AnchorReaderApp());

    expect(find.text('AnchorReader'), findsOneWidget);
    expect(find.text('导入 EPUB'), findsOneWidget);
    expect(find.text('打开内置样书'), findsOneWidget);
    expect(find.text('书架'), findsOneWidget);
  });
}
