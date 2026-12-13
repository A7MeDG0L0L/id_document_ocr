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

  test('records the time step of each token', () {
    final result = decoder.decode(rows([1, 1, 0, 1, 2, 4, 3, 3], 5), [1, 8, 5]);
    expect(result.steps, [0, 3, 4, 5, 6]);
    expect(result.stepCount, 8);
  });

  group('rightmostTokenRun', () {
    // 40 steps over 400 px: 10 px a step.
    CtcResult at(List<int> steps) => CtcResult(
          [for (final _ in steps) 'ب'],
          [for (final _ in steps) 0.9],
          steps: steps,
          stepCount: 40,
        );

    test('keeps the run at the right edge, drops letters far to its left', () {
      final run = rightmostTokenRun(at([2, 3, 30, 32, 34, 36, 38]), 400,
          maxGap: 30, maxEndGap: 60);
      expect(run, (300, 390));
    });

    test('a gap up to maxGap stays inside the run (a compound name)', () {
      final run = rightmostTokenRun(at([26, 28, 31, 33, 38]), 400,
          maxGap: 50, maxEndGap: 60);
      expect(run, (260, 390));
    });

    test('null when the run ends far from the right edge', () {
      expect(
        rightmostTokenRun(at([5, 6, 7]), 400, maxGap: 30, maxEndGap: 60),
        isNull,
      );
    });

    test('only counted tokens are measured: a space does not bridge a gap', () {
      final ctc = CtcResult(
        ['ن', ' ', 'د', 'م', 'ح', 'م'],
        [0.9, 0.9, 0.9, 0.9, 0.9, 0.9],
        steps: [24, 28, 32, 34, 36, 39],
        stepCount: 42,
      );
      // 400 px over 42 steps: about 9.5 px a step; maxGap 40 px = 4 steps.
      expect(
        rightmostTokenRun(ctc, 400, maxGap: 40, maxEndGap: 80)!.$1,
        229, // the space bridges the stray letter
      );
      expect(
        rightmostTokenRun(ctc, 400,
                maxGap: 40, maxEndGap: 80, counts: (t) => t.trim().isNotEmpty)!
            .$1,
        305, // from the name's first letter
      );
    });

    test('steps past stepCount (padding beside a short line) are ignored', () {
      final ctc = CtcResult(
        ['ب', 'ب', 'ب'],
        [0.9, 0.9, 0.9],
        steps: [20, 24, 31],
        stepCount: 30,
      );
      expect(
          rightmostTokenRun(ctc, 300, maxGap: 50, maxEndGap: 60), (200, 250));
    });

    test('null without tokens or positions', () {
      expect(
        rightmostTokenRun(const CtcResult([], []), 400,
            maxGap: 30, maxEndGap: 60),
        isNull,
      );
      expect(
        rightmostTokenRun(const CtcResult(['ب'], [0.9]), 400,
            maxGap: 30, maxEndGap: 60),
        isNull,
      );
      expect(
        rightmostTokenRun(
            const CtcResult(['ب'], [0.9], steps: [3], stepCount: 0), 400,
            maxGap: 30, maxEndGap: 60),
        isNull,
      );
    });
  });
}
