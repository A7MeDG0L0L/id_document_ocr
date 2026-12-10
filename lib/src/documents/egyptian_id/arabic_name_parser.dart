import 'package:flutter/foundation.dart';

import '../../engine/arabic_text.dart';

/// Words of the card's printed header, never part of a name.
const Set<String> _headerWords = {
  'جمهورية',
  'مصر',
  'العربية',
  'بطاقة',
  'تحقيق',
  'الشخصية',
  'وزارة',
  'الداخلية',
};

/// Words that bind to the following word in a compound name (عبد الله).
const Set<String> _bindForward = {'عبد', 'ابو', 'أبو'};

/// Words that bind to the preceding word in a compound name (نور الدين).
const Set<String> _bindBackward = {'الله', 'الدين'};

/// The first three parts of an Egyptian name.
@immutable
class ParsedArabicName {
  /// Creates a parsed name.
  const ParsedArabicName(this.first, this.second, this.third);

  /// The person's own name (the card's first line).
  final String? first;

  /// The father's name.
  final String? second;

  /// The grandfather's name.
  final String? third;

  @override
  String toString() => 'ParsedArabicName($first | $second | $third)';
}

/// Whether [line] looks like part of the card header rather than a name.
bool isHeaderLine(String line) =>
    cleanArabicName(line).split(' ').any(_headerWords.contains);

/// Splits a cleaned name line into name units, keeping compound names
/// together: «عبد»/«أبو» bind to the next word, «الله»/«الدين» to the previous.
List<String> splitNameUnits(String line) {
  final words = cleanArabicName(line).split(' ').where((w) => w.isNotEmpty);
  final units = <String>[];
  String? pending;
  for (final word in words) {
    if (pending != null) {
      units.add('$pending $word');
      pending = null;
    } else if (_bindForward.contains(word)) {
      pending = word;
    } else if (_bindBackward.contains(word) && units.isNotEmpty) {
      units[units.length - 1] = '${units.last} $word';
    } else {
      units.add(word);
    }
  }
  if (pending != null) units.add(pending);
  return units;
}

/// Reads the first, second and third name from the card's name lines, in
/// reading order (top to bottom). Header lines and lines with fewer than two
/// Arabic letters are skipped.
///
/// The card prints the person's own name alone on the first line and the
/// rest of the name on the second. With only one usable line, its first three
/// units are used.
ParsedArabicName parseEgyptianName(List<String> lines) {
  final usable = [
    for (final line in lines)
      if (!isHeaderLine(line) &&
          cleanArabicName(line).replaceAll(' ', '').length >= 2)
        line,
  ];
  if (usable.isEmpty) return const ParsedArabicName(null, null, null);
  if (usable.length == 1) {
    final units = splitNameUnits(usable.first);
    return ParsedArabicName(
      units.isNotEmpty ? units[0] : null,
      units.length > 1 ? units[1] : null,
      units.length > 2 ? units[2] : null,
    );
  }
  final first = splitNameUnits(usable[0]).join(' ');
  final rest = splitNameUnits(usable[1]);
  return ParsedArabicName(
    first.isEmpty ? null : first,
    rest.isNotEmpty ? rest[0] : null,
    rest.length > 1 ? rest[1] : null,
  );
}
