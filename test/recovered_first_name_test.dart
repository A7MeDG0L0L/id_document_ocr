import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';

void main() {
  String? reject(String text, [String below = 'محمد علي حسن']) =>
      EgyptianIdReader.recoveredFirstNameRejection(text, below);

  group('recoveredFirstNameRejection', () {
    test('takes one name, including a compound', () {
      expect(reject('أحمد'), isNull);
      expect(reject('عبد الرحمن'), isNull); // one unit: عبدالرحمن
      expect(reject('نورالدين'), isNull);
    });

    test('rejects a stray background letter beside the name', () {
      // Read right to left: the stray mark sits left of the name, so it
      // ends the text, and would otherwise be glued on («أحمدن»).
      expect(reject('أحمد ن'), 'lone-letter');
      expect(reject('محمد ا ر'), 'lone-letter');
    });

    test('rejects too little, the title, two names and a bare compound word',
        () {
      expect(reject('ا'), 'letters');
      expect(reject(''), 'letters');
      expect(reject('بطاقة تحقيق الشخصية'), 'header');
      expect(reject('أحمد كمال'), 'units=2');
      expect(reject('عبد'), 'compound-word');
      expect(reject('الدين'), 'compound-word');
    });

    test('rejects a name of the line below (it was read twice)', () {
      expect(reject('علي'), 'repeat');
      expect(reject('علي', 'سامح كمال'), isNull);
    });
  });
}
