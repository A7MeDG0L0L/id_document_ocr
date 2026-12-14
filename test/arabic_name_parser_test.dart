import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:id_document_ocr/src/documents/egyptian_id/arabic_name_parser.dart'
    show
        isHeaderLine,
        looksLikeHeaderLine,
        looksLikeSubtitle,
        substringEditDistance;

void main() {
  group('splitNameUnits', () {
    test('binds compound names, spelled as the card prints them', () {
      // «عبد» is printed joined to its name; a space read inside is dropped.
      expect(
          splitNameUnits('محمد عبد الله السيد'), ['محمد', 'عبدالله', 'السيد']);
      expect(splitNameUnits('عبدالرحمن علي'), ['عبدالرحمن', 'علي']);
      // «أبو» keeps its space.
      expect(splitNameUnits('أبو بكر علي'), ['أبو بكر', 'علي']);
      // «الدين»/«الله» join a letter that doesn't connect forward...
      expect(splitNameUnits('نور الدين علي'), ['نورالدين', 'علي']);
      // ...and keep the space after one that does.
      expect(splitNameUnits('سيف الدين علي'), ['سيف الدين', 'علي']);
    });

    test('a lone letter after a non-connecting one ends that word', () {
      // The recognizer split «محمود» at the gap after «و».
      expect(splitNameUnits('محمو د علي'), ['محمود', 'علي']);
      // After a connecting letter it stays a separate unit.
      expect(splitNameUnits('سامح ع علي'), ['سامح', 'ع', 'علي']);
    });

    test('a trailing «عبد» stays on its own', () {
      expect(splitNameUnits('أحمد عبد'), ['أحمد', 'عبد']);
    });
  });

  group('parseEgyptianName', () {
    test('first line is the own name, second line the rest', () {
      final name = parseEgyptianName(['يوسف', 'محمود عبد الحميد السيد']);
      expect(name.first, 'يوسف');
      expect(name.second, 'محمود');
      expect(name.third, 'عبدالحميد');
    });

    test('a compound own name stays whole', () {
      final name = parseEgyptianName(['عبد الرحمن', 'خالد منصور']);
      expect(name.first, 'عبدالرحمن');
      expect(name.second, 'خالد');
      expect(name.third, 'منصور');
    });

    test('skips header lines and noise', () {
      final name =
          parseEgyptianName(['بطاقة تحقيق الشخصية', 'ـ', 'سارة', 'أحمد فهمي']);
      expect(name.first, 'سارة');
      expect(name.second, 'أحمد');
      expect(name.third, 'فهمي');
    });

    test('a lone line of several names is the second line', () {
      // The first line (one name) was missed: never shift the father's name
      // into the first name.
      final name = parseEgyptianName(['سمير بكر عبده']);
      expect([name.first, name.second, name.third], [null, 'سمير', 'بكر']);
    });

    test('a lone line of one name is the first line', () {
      final name = parseEgyptianName(['هالة']);
      expect([name.first, name.second, name.third], ['هالة', null, null]);
    });

    test('nothing usable gives nulls', () {
      final name = parseEgyptianName(['', '١٢٣']);
      expect([name.first, name.second, name.third], [null, null, null]);
    });
  });

  group('header lines read with OCR slips', () {
    test('substringEditDistance ignores text around the run', () {
      expect(substringEditDistance('abc', 'abc'), 0);
      expect(substringEditDistance('xxabcxx', 'abc'), 0);
      expect(substringEditDistance('abd', 'abc'), 1);
      expect(substringEditDistance('ac', 'abc'), 1);
      expect(substringEditDistance('', 'abc'), 3);
    });

    // Real misreadings of «بطاقة تحقيق الشخصية» from a phone's photos.
    for (final read in [
      'بطاقة تحقيق الشخصية',
      'بطاقةة تحقيق الشخصية',
      'بصاقة خقيق الشخصب',
      'بطاقة غحقيق الشخصية',
      'بطاقة تحقيق الدخمية',
      'بطاققة غقيق الشخصية',
    ]) {
      test('«$read» is the subtitle', () {
        expect(looksLikeSubtitle(read), isTrue);
        expect(isHeaderLine(read), isTrue);
      });
    }

    test('a misread first header line is a header line', () {
      expect(looksLikeHeaderLine('جمورية صة الحربيَة'), isTrue);
      expect(isHeaderLine('جمورية صة الحربيَة'), isTrue);
    });

    for (final name in [
      'محمد احمد علي',
      'عبدالرحمن محمود حسن',
      'فاطمة الزهراء',
      'محمود',
      'ابراهيم عبدالعزيز',
    ]) {
      test('«$name» is a name, not a header', () {
        expect(looksLikeSubtitle(name), isFalse);
        expect(looksLikeHeaderLine(name), isFalse);
        expect(isHeaderLine(name), isFalse);
      });
    }

    test('other card text is not the subtitle', () {
      expect(looksLikeSubtitle('محافظة القاهرة'), isFalse);
      expect(looksLikeSubtitle('شارع التحرير الدقي الجيزة'), isFalse);
    });
  });
}
