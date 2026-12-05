import 'package:anchor_reader/data/services/dictionary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dictionary text turns escaped newlines into real newlines', () {
    final result = DictionaryService.normalizeDictionaryText(
      'n. 头巾\\n\\tvt. 罩上\\n覆盖',
    );
    expect(result, 'n. 头巾\n\tvt. 罩上\n覆盖');
  });
}
