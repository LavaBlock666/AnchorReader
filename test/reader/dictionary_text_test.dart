import 'package:anchor_reader/data/services/dictionary/dictionary_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dictionary text turns escaped and raw CR/LF into real newlines', () {
    final result = DictionaryService.normalizeDictionaryText(
      'n. 头巾\\n\\tvt. 罩上\\n覆盖\\r\\n[网络]\\r示例\r\n尾行\r',
    );
    expect(result, 'n. 头巾\n\tvt. 罩上\n覆盖\n[网络]\n示例\n尾行\n');
  });
}
