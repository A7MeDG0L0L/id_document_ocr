import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../native/ort_bridge.dart';
import 'arabic_text.dart';
import 'ctc_decoder.dart';
import 'db_postprocess.dart';
import 'image_ops.dart';

const String _bundled = 'packages/id_document_ocr/assets/models';

/// The detector, recognizer and dictionary the engine runs.
@immutable
class OcrModels {
  /// Creates a model set. [dictionaryAsset] is an asset key whose text holds
  /// one dictionary entry per line, matching [recognizer]'s classes.
  const OcrModels({
    required this.detector,
    required this.recognizer,
    required this.dictionaryAsset,
  });

  /// The models bundled with this package: the PaddleOCR PP-OCRv5 mobile
  /// detector and PaddleOCR's PP-OCRv5 Arabic mobile recognizer.
  static const OcrModels bundled = OcrModels(
    detector: OrtModelSource.asset('$_bundled/det_ppocrv5_mobile_v1.onnx'),
    recognizer:
        OrtModelSource.asset('$_bundled/rec_arabic_ppocrv5_mobile_v1.onnx'),
    dictionaryAsset: '$_bundled/ppocrv5_arabic_dict_v1.txt',
  );

  /// The text detector.
  final OrtModelSource detector;

  /// The text recognizer.
  final OrtModelSource recognizer;

  /// Asset key of the recognizer's dictionary.
  final String dictionaryAsset;
}

/// One recognized line.
@immutable
class RecognizedLine {
  /// Creates a line.
  const RecognizedLine(this.rect, this.text, this.visualTokens, this.confidence,
      {this.textRect});

  /// Where the line is, in the image that was read (padded as it was read).
  final PixelRect rect;

  /// The detected text itself, before padding, when known.
  final PixelRect? textRect;

  /// The text in reading order.
  final String text;

  /// The raw tokens in visual (left-to-right image) order.
  final List<String> visualTokens;

  /// Mean character probability, from 0 to 1.
  final double confidence;

  @override
  String toString() =>
      'RecognizedLine("$text", ${confidence.toStringAsFixed(2)})';
}

/// Text detection plus recognition with PaddleOCR models on ONNX Runtime.
///
/// Model calls go through a platform channel and must be made from the root
/// isolate. Image pre- and post-processing runs in short-lived isolates.
class PaddleOcrEngine {
  PaddleOcrEngine._(this._det, this._rec, this._decoder);

  final OrtSession _det;
  final OrtSession _rec;
  final CtcDecoder _decoder;

  /// Loads the models. [threads] is ONNX Runtime's intra-op thread count per
  /// session; null lets the plugin pick (CPU cores, at most 4).
  static Future<PaddleOcrEngine> create({
    OcrModels models = OcrModels.bundled,
    int? threads,
  }) async {
    final dictionary = await rootBundle.loadString(models.dictionaryAsset);
    final det = await OrtSession.create(models.detector, threads: threads);
    try {
      final rec = await OrtSession.create(models.recognizer, threads: threads);
      return PaddleOcrEngine._(
          det, rec, CtcDecoder.fromDictionaryText(dictionary));
    } catch (_) {
      await det.close();
      rethrow;
    }
  }

  /// Finds text boxes in [image], in [image] pixels, top to bottom.
  Future<List<TextBox>> detect(RgbaImage image) async {
    final input = await Isolate.run(() => toDetInput(image));
    final out = await _det.run({
      _det.inputNames.first:
          OrtTensor(input.data, [1, 3, input.height, input.width]),
    });
    final prob = out[_det.outputNames.first] ?? out.values.first;
    final w = prob.shape.last;
    final h = prob.shape[prob.shape.length - 2];
    return Isolate.run(() => dbPostprocess(
          prob.data,
          w,
          h,
          scaleX: input.scaleX * w / input.width,
          scaleY: input.scaleY * h / input.height,
        ));
  }

  /// Recognizes the single text line in [line].
  Future<CtcResult> recognize(RgbaImage line) async {
    final (data, width, lineWidth) = await Isolate.run(() => toRecInput(line));
    final out = await _rec.run({
      _rec.inputNames.first: OrtTensor(data, [1, 3, 48, width]),
    });
    final logits = out[_rec.outputNames.first] ?? out.values.first;
    final result = _decoder.decode(logits.data, logits.shape);
    if (lineWidth >= width) return result;
    // A short line is padded on the right: only the first steps cover it.
    return CtcResult(
      result.tokens,
      result.confidences,
      steps: result.steps,
      stepCount: math.max(1, (result.stepCount * lineWidth / width).ceil()),
    );
  }

  /// Detects the lines in [image] and recognizes each one. Lines are padded
  /// vertically by [linePadding] of their height before recognition.
  Future<List<RecognizedLine>> readLines(
    RgbaImage image, {
    double linePadding = 0.15,
  }) async {
    final boxes = await detect(image);
    final lines = groupIntoLines(boxes);
    final result = <RecognizedLine>[];
    for (final rect in lines) {
      final padded = padRect(rect, linePadding, image.width, image.height);
      final ctc = await recognize(crop(image, padded));
      result.add(RecognizedLine(
        padded,
        foldPresentationForms(visualToLogical(ctc.tokens).join()),
        ctc.tokens,
        ctc.confidence,
        textRect: rect,
      ));
    }
    return result;
  }

  /// Releases both native sessions.
  Future<void> dispose() async {
    await _det.close();
    await _rec.close();
  }
}

/// [rect] grown by [fraction] of its height on every side, kept inside the image.
PixelRect padRect(
    PixelRect rect, double fraction, int imageWidth, int imageHeight) {
  final pad = math.max(1, (rect.height * fraction).round());
  return PixelRect(
    rect.left - pad,
    rect.top - pad,
    rect.width + 2 * pad,
    rect.height + 2 * pad,
  ).clampTo(imageWidth, imageHeight);
}
