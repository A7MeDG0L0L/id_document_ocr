import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';

void main() {
  group('splitNameUnits', () {
    test('binds compound names', () {
      expect(
          splitNameUnits('محمد عبد الله السيد'), ['محمد', 'عبد الله', 'السيد']);
      expect(splitNameUnits('نور الدين أبو بكر'), ['نور الدين', 'أبو بكر']);
      expect(splitNameUnits('عبدالرحمن علي'), ['عبدالرحمن', 'علي']);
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
      expect(name.third, 'عبد الحميد');
    });

    test('a compound own name stays whole', () {
      final name = parseEgyptianName(['عبد الرحمن', 'خالد منصور']);
      expect(name.first, 'عبد الرحمن');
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

    test('one line gives up to three units', () {
      final name = parseEgyptianName(['هالة سمير بكر عبده']);
      expect([name.first, name.second, name.third], ['هالة', 'سمير', 'بكر']);
    });

    test('nothing usable gives nulls', () {
      final name = parseEgyptianName(['', '١٢٣']);
      expect([name.first, name.second, name.third], [null, null, null]);
    });
  });
}
