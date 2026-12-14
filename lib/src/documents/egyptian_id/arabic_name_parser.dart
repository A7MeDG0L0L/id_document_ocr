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

/// Letters that never join the letter after them.
const Set<String> _nonConnecting = {
  'ا', 'أ', 'إ', 'آ', 'د', 'ذ', 'ر', 'ز', 'و', 'ؤ', 'ء', 'ة', //
};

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

/// Whether [line] looks like part of the card header rather than a name:
/// it holds a header word, or it reads like one of the two header lines
/// with OCR slips («بصاقة خقيق الشخصب»).
bool isHeaderLine(String line) =>
    cleanArabicName(line).split(' ').any(_headerWords.contains) ||
    looksLikeHeaderLine(line);

/// The card's two printed header lines, letters only.
const String _headerTitle = 'جمهوريةمصرالعربية';
const String _headerSubtitle = 'بطاقةتحقيقالشخصية';

/// Whether [line] reads like the subtitle «بطاقة تحقيق الشخصية», allowing OCR
/// slips: at most a third of its letters wrong, missing or extra. Extra text
/// on either side of it is ignored.
bool looksLikeSubtitle(String line) => _readsLike(line, _headerSubtitle);

/// Whether [line] reads like either header line, «جمهورية مصر العربية» or
/// «بطاقة تحقيق الشخصية», as [looksLikeSubtitle] allows.
bool looksLikeHeaderLine(String line) =>
    _readsLike(line, _headerTitle) || _readsLike(line, _headerSubtitle);

bool _readsLike(String line, String target) {
  final letters = cleanArabicName(line).replaceAll(' ', '');
  if (letters.length * 2 < target.length) return false;
  return substringEditDistance(letters, target) * 3 <= target.length;
}

/// The fewest letters to change, add or drop to turn some run of [text]
/// into [target]: text before and after that run costs nothing.
@visibleForTesting
int substringEditDistance(String text, String target) {
  // Row i: target's first i letters; column j: text's first j letters.
  // Row 0 is all zeros (any text before the run is free).
  var previous = List<int>.filled(text.length + 1, 0);
  for (var i = 1; i <= target.length; i++) {
    final current = List<int>.filled(text.length + 1, 0)..[0] = i;
    for (var j = 1; j <= text.length; j++) {
      final substitute = previous[j - 1] +
          (target.codeUnitAt(i - 1) == text.codeUnitAt(j - 1) ? 0 : 1);
      final drop = previous[j] + 1;
      final add = current[j - 1] + 1;
      current[j] = substitute < drop
          ? (substitute < add ? substitute : add)
          : (drop < add ? drop : add);
    }
    previous = current;
  }
  // Any text after the run is free: the best end column.
  return previous.reduce((a, b) => a < b ? a : b);
}

/// Splits a cleaned name line into name units, keeping compound names
/// together: «عبد»/«أبو» bind to the next word, «الله»/«الدين» to the previous.
List<String> splitNameUnits(String line) {
  final words = cleanArabicName(line).split(' ').where((w) => w.isNotEmpty);
  final units = <String>[];
  String? pending;
  for (final word in words) {
    // A lone letter after one that doesn't connect forward is the end of the
    // same word, split at that gap by the recognizer («محمو د» = «محمود»).
    if (word.length == 1 &&
        pending == null &&
        units.isNotEmpty &&
        _nonConnecting.contains(units.last[units.last.length - 1])) {
      units[units.length - 1] = '${units.last}$word';
      continue;
    }
    if (pending != null) {
      // The card prints «عبد» joined to the name it binds («عبدالحميد»);
      // «أبو» goes either way, so it keeps its space.
      units.add(pending == 'عبد' ? '$pending$word' : '$pending $word');
      pending = null;
    } else if (_bindForward.contains(word)) {
      pending = word;
    } else if (_bindBackward.contains(word) && units.isNotEmpty) {
      // «الله»/«الدين» are printed joined after a letter that doesn't
      // connect forward («نورالدين»), with a space after one that does
      // («سيف الدين»).
      final last = units.last;
      final joined = _nonConnecting.contains(last[last.length - 1]);
      units[units.length - 1] =
          joined ? '${units.last}$word' : '${units.last} $word';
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
    // The first line holds one name; a lone line of several is the second
    // line (the detector missed a short first name): the first name stays
    // unread rather than taking the father's.
    if (units.length >= 2) return ParsedArabicName(null, units[0], units[1]);
    return ParsedArabicName(units.isNotEmpty ? units[0] : null, null, null);
  }
  final first = splitNameUnits(usable[0]).join(' ');
  final rest = splitNameUnits(usable[1]);
  return ParsedArabicName(
    first.isEmpty ? null : first,
    rest.isNotEmpty ? rest[0] : null,
    rest.length > 1 ? rest[1] : null,
  );
}
