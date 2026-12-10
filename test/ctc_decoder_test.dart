import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/src/engine/ctc_decoder.dart';

/// One-hot-ish rows: [winners] are class indices per time step; each row gives
/// the winner [p] and spreads the rest evenly.
Float32List rows(List<int> winners, int classes, {double p = 0.9}) {
  final out = Float32List(winners.length * classes);
  for (var t = 0; t < winners.length; t++) {
    for (var c = 0; c < classes; c++) {
      out[t * classes + c] = c == winners[t] ? p : (1 - p) / (classes - 1);
    }
  }
  return out;
}

void main() {
  final decoder =
      CtcDecoder(['أ', 'ب', '٠']); // classes: blank, 3 entries, space = 5

  test('collapses repeats, drops blanks, maps the last class to a space', () {
    final result = decoder.decode(rows([1, 1, 0, 1, 2, 4, 3, 3], 5), [1, 8, 5]);
    expect(result.tokens, ['أ', 'أ', 'ب', ' ', '٠']);
    expect(result.confidence, closeTo(0.9, 1e-6));
    expect(result.visualText, 'أأب ٠');
  });

  test('accepts output without the space class', () {
    final result = decoder.decode(rows([2, 0, 3], 4), [1, 3, 4]);
    expect(result.tokens, ['ب', '٠']);
  });

  test('turns logits into probabilities for confidence', () {
    final logits = Float32List.fromList([0, 5, 0, 0, 0, 0, 0, 5, 0, 0]);
    final result = decoder.decode(logits, [1, 2, 5]);
    expect(result.tokens, ['أ', 'ب']);
    final expected = math.exp(5) / (math.exp(5) + 4);
    expect(result.confidence, closeTo(expected, 1e-6));
  });

  test('rejects a dictionary that does not match the model', () {
    expect(() => decoder.decode(rows([1], 9), [1, 1, 9]), throwsArgumentError);
  });

  test('fromDictionaryText ignores trailing blank lines and CR', () {
    final d = CtcDecoder.fromDictionaryText('أ\r\nب\n٠\n\n');
    expect(d.dictionarySize, 3);
  });
}
