import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Greedy CTC output: one token per kept time step, in the model's
/// visual (left-to-right image) order.
@immutable
class CtcResult {
  /// Creates a result.
  const CtcResult(
    this.tokens,
    this.confidences, {
    this.steps = const [],
    this.stepCount = 0,
  });

  /// Decoded characters. A token can be longer than one code unit (for
  /// example the space class), so callers work on tokens, not code units.
  final List<String> tokens;

  /// The probability of each token, from 0 to 1.
  final List<double> confidences;

  /// The time step each token was read at (left to right), when known.
  final List<int> steps;

  /// How many time steps the line had (they span its width evenly).
  final int stepCount;

  /// Mean token probability, or 0 when nothing was decoded.
  double get confidence => confidences.isEmpty
      ? 0
      : confidences.reduce((a, b) => a + b) / confidences.length;

  /// The tokens joined, still in visual order.
  String get visualText => tokens.join();
}

/// The pixel span `(left, right)`, in a line [width] pixels wide, of [ctc]'s
/// right-most run of tokens: tokens at most [maxGap] pixels apart. Only tokens
/// [counts] accepts (all by default) are measured, so a space or a mark read
/// in a gap does not bridge it. Null when no such token was read, positions
/// are unknown, or the run ends more than [maxEndGap] pixels before the
/// right edge.
///
/// Right-aligned text (an Arabic line) beside an empty, patterned area reads
/// as the text plus a few stray letters; the run trims them off.
(int, int)? rightmostTokenRun(
  CtcResult ctc,
  int width, {
  required double maxGap,
  required double maxEndGap,
  bool Function(String token)? counts,
}) {
  if (ctc.steps.length != ctc.tokens.length || ctc.stepCount <= 0) {
    return null;
  }
  // Steps past stepCount fall on padding beside the line, not on it.
  final steps = [
    for (var i = 0; i < ctc.tokens.length; i++)
      if (ctc.steps[i] < ctc.stepCount &&
          (counts == null || counts(ctc.tokens[i])))
        ctc.steps[i],
  ];
  if (steps.isEmpty) return null;
  final pxPerStep = width / ctc.stepCount;
  final gapSteps = math.max(1, (maxGap / pxPerStep).round());
  var i = steps.length - 1;
  while (i > 0 && steps[i] - steps[i - 1] <= gapSteps) {
    i--;
  }
  final left = (steps[i] * pxPerStep).round();
  final right = math.min(width, ((steps.last + 1) * pxPerStep).round());
  if (width - right > maxEndGap) return null;
  return (left, right);
}

/// Decodes a PaddleOCR CTC recognizer's output.
///
/// Class 0 is the CTC blank, classes 1 to N map to the dictionary lines in
/// order, and a final extra class (when the output has N + 2 classes) is a
/// space.
class CtcDecoder {
  /// Builds a decoder from dictionary lines.
  CtcDecoder(List<String> dictionary)
      : _classes = <String>['', ...dictionary, ' '];

  /// Builds a decoder from a dictionary file's text, one entry per line.
  factory CtcDecoder.fromDictionaryText(String text) {
    final lines = text.split('\n').map((l) => l.replaceAll('\r', '')).toList();
    while (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return CtcDecoder(lines);
  }

  final List<String> _classes;

  /// Number of dictionary entries.
  int get dictionarySize => _classes.length - 2;

  /// Decodes `[1, T, C]` (or `[T, C]`) model output.
  CtcResult decode(Float32List output, List<int> shape) {
    final classes = shape.last;
    final steps = output.length ~/ classes;
    if (classes > _classes.length || classes < _classes.length - 1) {
      throw ArgumentError(
        'Model has $classes classes but the dictionary implies '
        '${_classes.length} (with space) or ${_classes.length - 1}.',
      );
    }
    final tokens = <String>[];
    final confidences = <double>[];
    final tokenSteps = <int>[];
    var previous = -1;
    for (var t = 0; t < steps; t++) {
      final row = t * classes;
      var best = 0;
      var bestValue = output[row];
      var rowMin = bestValue;
      for (var c = 1; c < classes; c++) {
        final v = output[row + c];
        if (v > bestValue) {
          bestValue = v;
          best = c;
        }
        if (v < rowMin) rowMin = v;
      }
      if (best != 0 && best != previous) {
        tokens.add(_classes[best]);
        tokenSteps.add(t);
        // The exported models end in softmax; fall back to it for logits.
        final isProbability = rowMin >= 0 && bestValue <= 1.0001;
        confidences.add(
          isProbability ? bestValue : _softmaxAt(output, row, classes, best),
        );
      }
      previous = best;
    }
    return CtcResult(
      tokens,
      confidences,
      steps: tokenSteps,
      stepCount: steps,
    );
  }

  static double _softmaxAt(Float32List v, int row, int classes, int index) {
    var max = v[row];
    for (var c = 1; c < classes; c++) {
      max = math.max(max, v[row + c]);
    }
    var sum = 0.0;
    for (var c = 0; c < classes; c++) {
      sum += math.exp(v[row + c] - max);
    }
    return math.exp(v[row + index] - max) / sum;
  }
}
