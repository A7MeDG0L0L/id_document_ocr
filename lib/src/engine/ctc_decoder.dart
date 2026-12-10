import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Greedy CTC output: one token per kept time step, in the model's
/// visual (left-to-right image) order.
@immutable
class CtcResult {
  /// Creates a result.
  const CtcResult(this.tokens, this.confidences);

  /// Decoded characters. A token can be longer than one code unit (for
  /// example the space class), so callers work on tokens, not code units.
  final List<String> tokens;

  /// The probability of each token, from 0 to 1.
  final List<double> confidences;

  /// Mean token probability, or 0 when nothing was decoded.
  double get confidence => confidences.isEmpty
      ? 0
      : confidences.reduce((a, b) => a + b) / confidences.length;

  /// The tokens joined, still in visual order.
  String get visualText => tokens.join();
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
        // The exported models end in softmax; fall back to it for logits.
        final isProbability = rowMin >= 0 && bestValue <= 1.0001;
        confidences.add(
          isProbability ? bestValue : _softmaxAt(output, row, classes, best),
        );
      }
      previous = best;
    }
    return CtcResult(tokens, confidences);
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
