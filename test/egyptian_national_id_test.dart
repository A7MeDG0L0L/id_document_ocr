import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';

/// Builds a synthetic, structurally valid number from its parts. These are
/// generated for tests only; none comes from a real card.
String synthetic({
  String century = '2',
  String date = '900115',
  String governorate = '01',
  String sequence = '234',
  int sexDigit = 5,
  int? check,
}) {
  final body = '$century$date$governorate$sequence$sexDigit';
  const weights = [2, 7, 6, 5, 4, 3, 2, 7, 6, 5, 4, 3, 2];
  var sum = 0;
  for (var i = 0; i < 13; i++) {
    sum += int.parse(body[i]) * weights[i];
  }
  return '$body${check ?? (11 - sum % 11) % 10}';
}

const String _arabicIndic = '٠١٢٣٤٥٦٧٨٩';
String toArabicIndic(String western) =>
    western.split('').map((d) => _arabicIndic[int.parse(d)]).join();

void main() {
  final today = DateTime(2026, 12, 10);

  group('EgyptianNationalId.tryParse', () {
    test('accepts a well-formed number and decodes it', () {
      final id = EgyptianNationalId.tryParse(synthetic(), today: today)!;
      expect(id.birthDate, DateTime.utc(1990, 1, 15));
      expect(id.sex, NationalIdSex.male);
      expect(id.governorateCode, '01');
      expect(id.governorate, 'Cairo');
      expect(id.checkDigitMatches, isTrue);
    });

    test('reads Arabic-Indic digits and ignores spaces', () {
      final s = synthetic();
      final spaced =
          '${toArabicIndic(s.substring(0, 7))} ${toArabicIndic(s.substring(7))}';
      expect(EgyptianNationalId.tryParse(spaced, today: today)?.digits, s);
    });

    test('2000s century and even sex digit', () {
      final id = EgyptianNationalId.tryParse(
        synthetic(century: '3', date: '050229', sexDigit: 4),
        today: today,
      );
      expect(id, isNull, reason: '2005 is not a leap year');
      final leap = EgyptianNationalId.tryParse(
        synthetic(century: '3', date: '040229', sexDigit: 4),
        today: today,
      )!;
      expect(leap.birthDate, DateTime.utc(2004, 2, 29));
      expect(leap.sex, NationalIdSex.female);
    });

    test('rejects a bad century, date, future date or governorate', () {
      expect(EgyptianNationalId.tryParse(synthetic(century: '1'), today: today),
          isNull);
      expect(
          EgyptianNationalId.tryParse(synthetic(date: '901315'), today: today),
          isNull);
      expect(
          EgyptianNationalId.tryParse(synthetic(date: '900230'), today: today),
          isNull);
      expect(
          EgyptianNationalId.tryParse(synthetic(century: '3', date: '270101'),
              today: today),
          isNull);
      expect(
          EgyptianNationalId.tryParse(synthetic(governorate: '20'),
              today: today),
          isNull);
    });

    test('accepts 88 (born abroad)', () {
      expect(
          EgyptianNationalId.tryParse(synthetic(governorate: '88'),
                  today: today)
              ?.governorate,
          'Born abroad');
    });

    test('rejects wrong lengths and letters', () {
      final s = synthetic();
      expect(EgyptianNationalId.tryParse(s.substring(0, 13), today: today),
          isNull);
      expect(EgyptianNationalId.tryParse('${s}1', today: today), isNull);
      expect(
          EgyptianNationalId.tryParse('${s.substring(0, 13)}x', today: today),
          isNull);
    });

    test('a wrong check digit is rejected unless allowed', () {
      final s = synthetic();
      final bad = synthetic(check: (int.parse(s[13]) + 1) % 10);
      expect(EgyptianNationalId.tryParse(bad, today: today), isNull);
      final lenient = EgyptianNationalId.tryParse(bad,
          today: today, requireCheckDigit: false)!;
      expect(lenient.checkDigitMatches, isFalse);
    });
  });

  group('nationalIdCandidates', () {
    test('maps a dot to zero and an alef stroke to one', () {
      final s = synthetic();
      final tokens = toArabicIndic(s)
          .split('')
          .map((d) => d == '٠'
              ? '.'
              : d == '١'
                  ? 'ا'
                  : d)
          .toList();
      expect(nationalIdCandidates(tokens), [s]);
    });

    test('drops other characters and spaces', () {
      final s = synthetic();
      expect(nationalIdCandidates(['ر', ...s.split(''), ' ', ':']), [s]);
    });

    test('returns every 14-digit window when too long, nothing when too short',
        () {
      final s = synthetic();
      expect(nationalIdCandidates(['9', ...s.split('')]),
          ['9${s.substring(0, 13)}', s]);
      expect(nationalIdCandidates(s.substring(0, 13).split('')), isEmpty);
    });
  });
}
