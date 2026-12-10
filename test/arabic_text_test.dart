import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/src/engine/arabic_text.dart';

List<String> chars(String s) => s.split('');

void main() {
  group('digitValue', () {
    test('folds Western, Arabic-Indic and Persian digits', () {
      expect(digitValue('7'), 7);
      expect(digitValue('٧'), 7);
      expect(digitValue('۷'), 7);
      expect(digitValue('ب'), isNull);
      expect(digitValue('.'), isNull);
    });
  });

  group('visualToLogical', () {
    test('reverses an Arabic run', () {
      // The recognizer reads the image left to right: «محمد» comes out as «دمحم».
      expect(visualToLogical(chars('دمحم')).join(), 'محمد');
    });

    test('keeps digit runs in order and moves them to the logical end', () {
      // Image, left to right: the number, a space, then the word drawn RTL.
      expect(visualToLogical(chars('١٢٣ دمحم')).join(), 'محمد ١٢٣');
    });

    test('never reverses an Arabic-Indic number (PaddleOCR pred_reverse does)',
        () {
      expect(visualToLogical(chars('٢٩٠٠١٠١')).join(), '٢٩٠٠١٠١');
    });

    test('keeps a date with slashes together', () {
      expect(visualToLogical(chars('٢٠٢٤/٠٥')).join(), '٢٠٢٤/٠٥');
    });

    test('works on multi-character tokens', () {
      expect(visualToLogical(['ب', ' ', 'ﷲ']).join(), 'ﷲ ب');
    });
  });

  group('foldPresentationForms', () {
    test('expands the Allah ligature and folds letter forms', () {
      expect(foldPresentationForms('عبدﷲ'), 'عبدالله');
      expect(foldPresentationForms('ﭪ'), 'ڤ');
    });
  });

  group('cleanArabicName', () {
    test('keeps letters and single spaces, drops marks, digits and punctuation',
        () {
      expect(cleanArabicName('  مُحَمَّد  ١٢:  أحمد ـ'), 'محمد أحمد');
    });
  });
}
