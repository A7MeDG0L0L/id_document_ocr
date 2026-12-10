/// Helpers for Arabic OCR output: reading order, digits and letter forms.
library;

/// Presentation-form glyphs in the PP-OCRv5 Arabic dictionary, mapped to
/// their base letters (what Unicode NFKC would give).
const Map<String, String> _presentationForms = {
  '\uFB59': '\u067E', // ﭙ -> پ
  '\uFB5A': '\u0680', // ﭚ -> ڀ
  '\uFB6A': '\u06A4', // ﭪ -> ڤ
  '\uFB6D': '\u06A4', // ﭭ -> ڤ
  '\uFB7A': '\u0686', // ﭺ -> چ
  '\uFB7D': '\u0686', // ﭽ -> چ
  '\uFDF2': '\u0627\u0644\u0644\u0647', // ﷲ -> الله
  '\uFDFC': '\u0631\u064A\u0627\u0644', // ﷼ -> ريال
};

/// The digit value (0-9) of a Western, Arabic-Indic (٠-٩) or Persian (۰-۹)
/// digit, or null.
int? digitValue(String char) {
  if (char.length != 1) return null;
  final c = char.codeUnitAt(0);
  if (c >= 0x30 && c <= 0x39) return c - 0x30;
  if (c >= 0x0660 && c <= 0x0669) return c - 0x0660;
  if (c >= 0x06F0 && c <= 0x06F9) return c - 0x06F0;
  return null;
}

bool _isLatinLetter(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

/// Whether [token] is written left to right inside Arabic text: digits and
/// Latin letters.
bool isLeftToRight(String token) {
  if (token.isEmpty) return false;
  final c = token.codeUnitAt(0);
  return digitValue(token) != null || _isLatinLetter(c);
}

bool _isNumberJoiner(String token) =>
    token == '/' ||
    token == '.' ||
    token == ':' ||
    token == '-' ||
    token == ',';

/// Converts recognizer tokens from visual (left-to-right image) order to
/// logical (reading) order for a right-to-left line.
///
/// Runs of digits and Latin letters keep their order; everything else is
/// reversed. Punctuation between two left-to-right tokens (as in ١٢/٠٥)
/// stays inside the run. This is the simple case of the Unicode bidi
/// algorithm for an Arabic paragraph, and it deliberately does not reverse
/// numbers the way PaddleOCR's `pred_reverse` does.
List<String> visualToLogical(List<String> visual) {
  final runs = <List<String>>[];
  var i = 0;
  while (i < visual.length) {
    if (isLeftToRight(visual[i])) {
      final run = <String>[visual[i]];
      var j = i + 1;
      while (j < visual.length) {
        if (isLeftToRight(visual[j])) {
          run.add(visual[j]);
          j++;
        } else if (_isNumberJoiner(visual[j]) &&
            j + 1 < visual.length &&
            isLeftToRight(visual[j + 1])) {
          run
            ..add(visual[j])
            ..add(visual[j + 1]);
          j += 2;
        } else {
          break;
        }
      }
      runs.add(run);
      i = j;
    } else {
      runs.add([visual[i]]);
      i++;
    }
  }
  return [for (final run in runs.reversed) ...run];
}

/// Replaces the dictionary's presentation-form glyphs with base letters.
String foldPresentationForms(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    out.write(_presentationForms[ch] ?? ch);
  }
  return out.toString();
}

/// Whether [rune] is an Arabic letter (not a digit, mark or punctuation).
bool isArabicLetter(int rune) =>
    (rune >= 0x0621 && rune <= 0x063A) ||
    (rune >= 0x0641 && rune <= 0x064A) ||
    rune == 0x0671 ||
    rune == 0x067E ||
    rune == 0x0680 ||
    rune == 0x0686 ||
    rune == 0x06A4 ||
    rune == 0x06A9 ||
    rune == 0x06AF ||
    rune == 0x06CC;

/// Keeps Arabic letters and single spaces, dropping tashkeel, tatweel,
/// digits and punctuation, and folds presentation forms first.
String cleanArabicName(String text) {
  final folded = foldPresentationForms(text);
  final out = StringBuffer();
  var lastWasSpace = true;
  for (final rune in folded.runes) {
    if (isArabicLetter(rune)) {
      out.writeCharCode(rune);
      lastWasSpace = false;
    } else if (rune == 0x20 && !lastWasSpace) {
      out.write(' ');
      lastWasSpace = true;
    }
  }
  return out.toString().trim();
}
