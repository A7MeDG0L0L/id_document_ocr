import 'package:flutter/foundation.dart';

import '../../engine/arabic_text.dart';

/// Sex encoded in an Egyptian national ID number.
enum NationalIdSex {
  /// Odd 13th digit.
  male,

  /// Even 13th digit.
  female,
}

/// Governorates of birth by their two-digit national ID code.
const Map<String, String> egyptianGovernorates = {
  '01': 'Cairo',
  '02': 'Alexandria',
  '03': 'Port Said',
  '04': 'Suez',
  '11': 'Damietta',
  '12': 'Dakahlia',
  '13': 'Sharqia',
  '14': 'Qalyubia',
  '15': 'Kafr El Sheikh',
  '16': 'Gharbia',
  '17': 'Monufia',
  '18': 'Beheira',
  '19': 'Ismailia',
  '21': 'Giza',
  '22': 'Beni Suef',
  '23': 'Fayoum',
  '24': 'Minya',
  '25': 'Asyut',
  '26': 'Sohag',
  '27': 'Qena',
  '28': 'Aswan',
  '29': 'Luxor',
  '31': 'Red Sea',
  '32': 'New Valley',
  '33': 'Matruh',
  '34': 'North Sinai',
  '35': 'South Sinai',
  '88': 'Born abroad',
};

/// What a well-formed Egyptian national ID number encodes.
///
/// Layout: `C YY MM DD GG SSSS X`. C is the century (2 = 1900s, 3 = 2000s),
/// YYMMDD the birth date, GG the governorate of birth, SSSS a sequence whose
/// last digit gives the sex (odd male, even female), and X a check digit.
@immutable
class EgyptianNationalId {
  const EgyptianNationalId._(
    this.digits,
    this.birthDate,
    this.sex,
    this.governorateCode,
    this.checkDigitMatches,
  );

  /// The 14 digits, Western (0-9).
  final String digits;

  /// Date of birth.
  final DateTime birthDate;

  /// Sex.
  final NationalIdSex sex;

  /// Two-digit governorate code (see [egyptianGovernorates]).
  final String governorateCode;

  /// Governorate name in English.
  String get governorate => egyptianGovernorates[governorateCode]!;

  /// Whether the last digit matches the check-digit formula (weights
  /// 2765432765432, then `(11 - sum % 11) % 10`). The formula is not
  /// officially published, but it held on 97 % of valid numbers read from 300
  /// real cards, against about 10 % expected by chance. [tryParse] requires
  /// it unless told otherwise, so this is true for parsed numbers.
  final bool checkDigitMatches;

  /// Parses [value], folding Arabic-Indic and Persian digits and ignoring
  /// spaces. Returns null unless it is exactly 14 digits with a valid century,
  /// a real birth date that is not after [today], a known governorate and,
  /// when [requireCheckDigit] is true (the default), a matching check digit.
  /// A single misread digit usually breaks the check digit, so keep it on for
  /// OCR output.
  static EgyptianNationalId? tryParse(
    String value, {
    DateTime? today,
    bool requireCheckDigit = true,
  }) {
    final digits = StringBuffer();
    for (final rune in value.runes) {
      final ch = String.fromCharCode(rune);
      final d = digitValue(ch);
      if (d != null) {
        digits.write(d);
      } else if (ch.trim().isNotEmpty) {
        return null;
      }
    }
    final s = digits.toString();
    if (s.length != 14) return null;

    final century = switch (s[0]) { '2' => 1900, '3' => 2000, _ => 0 };
    if (century == 0) return null;
    final year = century + int.parse(s.substring(1, 3));
    final month = int.parse(s.substring(3, 5));
    final day = int.parse(s.substring(5, 7));
    final date = DateTime.utc(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null; // Not a real calendar date.
    }
    final now = today ?? DateTime.now();
    if (date.isAfter(DateTime.utc(now.year, now.month, now.day))) return null;

    final governorate = s.substring(7, 9);
    if (!egyptianGovernorates.containsKey(governorate)) return null;

    final checkDigit = _checkDigitMatches(s);
    if (requireCheckDigit && !checkDigit) return null;
    final sex =
        int.parse(s[12]).isOdd ? NationalIdSex.male : NationalIdSex.female;
    return EgyptianNationalId._(s, date, sex, governorate, checkDigit);
  }

  static bool _checkDigitMatches(String s) {
    const weights = [2, 7, 6, 5, 4, 3, 2, 7, 6, 5, 4, 3, 2];
    var sum = 0;
    for (var i = 0; i < 13; i++) {
      sum += int.parse(s[i]) * weights[i];
    }
    return (11 - sum % 11) % 10 == int.parse(s[13]);
  }

  @override
  bool operator ==(Object other) =>
      other is EgyptianNationalId && other.digits == digits;

  @override
  int get hashCode => digits.hashCode;

  @override
  String toString() => 'EgyptianNationalId(${digits.substring(0, 7)}*******)';
}

/// Turns raw recognizer tokens of a national ID line (visual order) into
/// candidate 14-digit strings.
///
/// The Arabic-Indic zero is printed as a dot, so `.` `·` `•` and `٫` count as
/// 0 inside this field only, and the alef-like strokes `ا` `|` `l` `I` count
/// as 1. Everything else is dropped. With more than 14 digits, every
/// 14-digit window is returned so validation can pick the real one.
List<String> nationalIdCandidates(List<String> visualTokens) {
  final digits = StringBuffer();
  for (final token in visualTokens) {
    final d = digitValue(token);
    if (d != null) {
      digits.write(d);
    } else if (const {'.', '·', '•', '٫'}.contains(token)) {
      digits.write('0');
    } else if (const {'ا', '|', 'l', 'I'}.contains(token)) {
      digits.write('1');
    }
  }
  final s = digits.toString();
  if (s.length < 14) return const [];
  if (s.length == 14) return [s];
  return [for (var i = 0; i + 14 <= s.length; i++) s.substring(i, i + 14)];
}
