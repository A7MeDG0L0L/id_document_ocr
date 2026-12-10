import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../engine/arabic_text.dart';
import '../../engine/image_ops.dart';
import '../../engine/paddle_ocr_engine.dart';
import '../field_result.dart';
import 'arabic_name_parser.dart';
import 'egyptian_national_id.dart';

/// Where fields sit on the Egyptian national ID card, as fractions of the
/// card's width and height (card in landscape, origin top-left).
///
/// The defaults come from four open-source projects that agree within a few
/// percent; the boxes are generous and right-anchored because Arabic lines are
/// right-aligned and vary in length.
@immutable
class EgyptianIdLayout {
  /// Creates a layout.
  const EgyptianIdLayout({
    required this.nameBlock,
    required this.frontNationalId,
    required this.backNationalId,
    required this.title,
    this.cardWidth = 1280,
  });

  /// The default layout of the current card design.
  static const EgyptianIdLayout standard = EgyptianIdLayout(
    nameBlock: ui.Rect.fromLTWH(0.38, 0.23, 0.60, 0.25),
    frontNationalId: ui.Rect.fromLTWH(0.40, 0.71, 0.59, 0.20),
    backNationalId: ui.Rect.fromLTWH(0.44, 0.02, 0.46, 0.17),
    title: ui.Rect.fromLTWH(0.44, 0.02, 0.40, 0.20),
  );

  /// ID-1 card aspect ratio (85.6 mm by 54 mm).
  static const double cardAspectRatio = 85.6 / 54.0;

  /// Both name lines on the front.
  final ui.Rect nameBlock;

  /// The 14-digit number on the front.
  final ui.Rect frontNationalId;

  /// The 14-digit number on the back.
  final ui.Rect backNationalId;

  /// The printed title on the front, used only to tell the card apart.
  final ui.Rect title;

  /// Width the card is scaled to before reading, in pixels.
  final int cardWidth;

  /// Height the card is scaled to before reading, in pixels.
  int get cardHeight => (cardWidth / cardAspectRatio).round();
}

/// What was read from the front of the card.
@immutable
class EgyptianIdFront {
  /// Creates a front result.
  const EgyptianIdFront({
    required this.nationalId,
    required this.firstName,
    required this.secondName,
    required this.thirdName,
    required this.nameLines,
    required this.titleFound,
    required this.elapsed,
  });

  /// The national ID number. Read only when it passed validation.
  final FieldResult<EgyptianNationalId> nationalId;

  /// The person's own name.
  final FieldResult<String> firstName;

  /// The father's name.
  final FieldResult<String> secondName;

  /// The grandfather's name.
  final FieldResult<String> thirdName;

  /// The raw name-block lines in reading order, for display or debugging.
  final List<String> nameLines;

  /// Whether the card's printed title was recognized. A false value with
  /// text read elsewhere suggests a different document.
  final bool titleFound;

  /// Time spent reading this side.
  final Duration elapsed;
}

/// What was read from the back of the card.
@immutable
class EgyptianIdBack {
  /// Creates a back result.
  const EgyptianIdBack({required this.nationalId, required this.elapsed});

  /// The national ID number. Read only when it passed validation.
  final FieldResult<EgyptianNationalId> nationalId;

  /// Time spent reading this side.
  final Duration elapsed;
}

/// Front and back combined.
@immutable
class EgyptianIdResult {
  const EgyptianIdResult._({
    required this.nationalId,
    required this.nationalIdMatchesBack,
    required this.front,
    required this.back,
  });

  /// Combines both sides.
  ///
  /// The number is read when one side gives a valid number and the other
  /// side does not contradict it. When both sides give different valid
  /// numbers, the number is unread rather than a guess.
  ///
  /// A number that only one side gave (not confirmed by the other) is kept
  /// only when its check digit matches, unless
  /// [requireCheckDigitWhenUnconfirmed] is false. A single misread digit can
  /// still pass the date and governorate checks; the check digit usually
  /// catches it. The formula itself is unofficial, so apps that see real
  /// cards fail it can turn this off.
  factory EgyptianIdResult.merge(
    EgyptianIdFront front, [
    EgyptianIdBack? back,
    bool requireCheckDigitWhenUnconfirmed = true,
  ]) {
    final f = front.nationalId;
    final b = back?.nationalId;
    final FieldResult<EgyptianNationalId> id;
    final bool? matches;
    if (f.isRead && b != null && b.isRead) {
      matches = f.value == b.value;
      id = matches
          ? FieldResult.read(
              f.value as EgyptianNationalId,
              confidence: math.max(f.confidence, b.confidence),
              votes: f.votes + b.votes,
              reads: f.reads + b.reads,
            )
          : FieldResult<EgyptianNationalId>.unread(
              raw: '${f.value!.digits} / ${b.value!.digits}');
    } else if (f.isRead || (b != null && b.isRead)) {
      matches = null;
      final single = f.isRead ? f : b!;
      id = single.value!.checkDigitMatches || !requireCheckDigitWhenUnconfirmed
          ? single
          : FieldResult<EgyptianNationalId>.unread(raw: single.value!.digits);
    } else {
      matches = null;
      id = FieldResult<EgyptianNationalId>.unread(raw: f.raw ?? b?.raw);
    }
    return EgyptianIdResult._(
      nationalId: id,
      nationalIdMatchesBack: matches,
      front: front,
      back: back,
    );
  }

  /// The national ID number, after the front/back check.
  final FieldResult<EgyptianNationalId> nationalId;

  /// True when both sides gave the same valid number, false when they gave
  /// different ones, null when only one side gave a valid number.
  final bool? nationalIdMatchesBack;

  /// The front result.
  final EgyptianIdFront front;

  /// The back result, if the back was read.
  final EgyptianIdBack? back;

  /// The person's own name.
  FieldResult<String> get firstName => front.firstName;

  /// The father's name.
  FieldResult<String> get secondName => front.secondName;

  /// The grandfather's name.
  FieldResult<String> get thirdName => front.thirdName;
}

/// Reads the Egyptian national ID card on the device.
///
/// ```dart
/// final reader = await EgyptianIdReader.create();
/// final front = await reader.readFront(frontJpeg, cardRegion: frontCrop);
/// final back = await reader.readBack(backJpeg, cardRegion: backCrop);
/// final result = EgyptianIdResult.merge(front, back);
/// await reader.dispose();
/// ```
///
/// `cardRegion` is the card's rectangle in the photo, as fractions (0 to 1)
/// of the decoded image's width and height. Pass it from your capture UI;
/// this version does not find the card by itself.
class EgyptianIdReader {
  EgyptianIdReader._(this._engine, this.layout);

  final PaddleOcrEngine _engine;

  /// The field layout in use.
  final EgyptianIdLayout layout;

  /// Loads the models. Reuse one reader for many cards; loading takes a moment.
  static Future<EgyptianIdReader> create({
    OcrModels models = OcrModels.bundled,
    EgyptianIdLayout layout = EgyptianIdLayout.standard,
    int? threads,
  }) async {
    final engine =
        await PaddleOcrEngine.create(models: models, threads: threads);
    return EgyptianIdReader._(engine, layout);
  }

  /// Reads the front from an encoded image (JPEG, PNG, ...). The result's
  /// `elapsed` includes decoding.
  Future<EgyptianIdFront> readFront(
    Uint8List imageBytes, {
    ui.Rect cardRegion = const ui.Rect.fromLTWH(0, 0, 1, 1),
  }) async {
    final watch = Stopwatch()..start();
    final card = await decodeCard(imageBytes, cardRegion: cardRegion);
    return _readFront(card, watch);
  }

  /// Reads the back from an encoded image (JPEG, PNG, ...). The result's
  /// `elapsed` includes decoding.
  Future<EgyptianIdBack> readBack(
    Uint8List imageBytes, {
    ui.Rect cardRegion = const ui.Rect.fromLTWH(0, 0, 1, 1),
  }) async {
    final watch = Stopwatch()..start();
    final card = await decodeCard(imageBytes, cardRegion: cardRegion);
    return _readBack(card, watch);
  }

  /// Reads the front from a card image that is already cropped and straight.
  Future<EgyptianIdFront> readFrontCard(RgbaImage card) =>
      _readFront(card, Stopwatch()..start());

  /// Reads the back from a card image that is already cropped and straight.
  Future<EgyptianIdBack> readBackCard(RgbaImage card) =>
      _readBack(card, Stopwatch()..start());

  Future<EgyptianIdFront> _readFront(RgbaImage card, Stopwatch watch) async {
    card = await _toCardSize(card);

    final titleLines = await _engine.readLines(_region(card, layout.title));
    final titleFound = titleLines.any((l) => _titleWords.any(l.text.contains));

    final nameLines = await _engine.readLines(_region(card, layout.nameBlock));
    final usable = [
      for (final l in nameLines)
        if (!isHeaderLine(l.text) &&
            cleanArabicName(l.text).replaceAll(' ', '').length >= 2)
          l,
    ];
    final parsed = parseEgyptianName([for (final l in usable) l.text]);
    final firstConfidence = usable.isEmpty ? 0.0 : usable.first.confidence;
    final restConfidence =
        usable.length > 1 ? usable[1].confidence : firstConfidence;

    final nationalId =
        await _readNationalId(_region(card, layout.frontNationalId));

    return EgyptianIdFront(
      nationalId: nationalId,
      firstName: _name(parsed.first, firstConfidence),
      secondName: _name(parsed.second, restConfidence),
      thirdName: _name(parsed.third, restConfidence),
      nameLines: [for (final l in nameLines) l.text],
      titleFound: titleFound,
      elapsed: watch.elapsed,
    );
  }

  Future<EgyptianIdBack> _readBack(RgbaImage card, Stopwatch watch) async {
    card = await _toCardSize(card);
    final nationalId = await _readNationalId(
      _region(card, layout.backNationalId),
      splitOnSlash: true,
    );
    return EgyptianIdBack(nationalId: nationalId, elapsed: watch.elapsed);
  }

  /// Releases the models.
  Future<void> dispose() => _engine.dispose();

  static const List<String> _titleWords = [
    'بطاقة',
    'تحقيق',
    'الشخصية',
    'جمهورية'
  ];

  static FieldResult<String> _name(String? value, double confidence) =>
      value == null || value.isEmpty
          ? const FieldResult<String>.unread()
          : FieldResult.read(value, confidence: confidence);

  Future<RgbaImage> _toCardSize(RgbaImage card) {
    if (card.width == layout.cardWidth && card.height == layout.cardHeight) {
      return SynchronousFuture(card);
    }
    final w = layout.cardWidth;
    final h = layout.cardHeight;
    return Isolate.run(() => resizeBilinear(card, w, h));
  }

  static RgbaImage _region(RgbaImage card, ui.Rect r) => crop(
        card,
        PixelRect(
          (r.left * card.width).round(),
          (r.top * card.height).round(),
          (r.width * card.width).round(),
          (r.height * card.height).round(),
        ),
      );

  /// Reads the number several ways (as found, stretched sideways, with CLAHE,
  /// and both) and keeps the valid 14-digit number most reads agree on.
  Future<FieldResult<EgyptianNationalId>> _readNationalId(
    RgbaImage region, {
    bool splitOnSlash = false,
  }) async {
    final lines = await _engine.readLines(region);
    RecognizedLine? best;
    var bestDigits = 0;
    for (final line in lines) {
      final count =
          line.visualTokens.where((t) => digitValue(t) != null).length;
      if (count > bestDigits) {
        best = line;
        bestDigits = count;
      }
    }
    final lineImage = best == null ? region : crop(region, best.rect);
    final variants = await Isolate.run(() {
      final contrast = clahe(lineImage);
      return [
        stretchHorizontal(lineImage, 1.5),
        contrast,
        stretchHorizontal(contrast, 1.5),
      ];
    });

    final reads = <(List<String>, double)>[
      if (best != null) (best.visualTokens, best.confidence),
    ];
    for (final variant in variants) {
      final ctc = await _engine.recognize(variant);
      reads.add((ctc.tokens, ctc.confidence));
    }

    final votes = <String, int>{};
    final confidence = <String, double>{};
    String? raw;
    for (final (tokens, conf) in reads) {
      final parts = splitOnSlash ? _splitOnSlash(tokens) : [tokens];
      for (final part in parts) {
        final candidates = nationalIdCandidates(part);
        raw ??= candidates.isEmpty ? null : candidates.first;
        for (final candidate in candidates.toSet()) {
          if (EgyptianNationalId.tryParse(candidate) == null) continue;
          votes[candidate] = (votes[candidate] ?? 0) + 1;
          confidence[candidate] = (confidence[candidate] ?? 0) + conf;
        }
      }
    }
    if (votes.isEmpty) {
      return FieldResult<EgyptianNationalId>.unread(raw: raw);
    }
    // Most votes wins; on a tie prefer a number whose check digit matches,
    // then the higher confidence.
    bool checks(String digits) =>
        EgyptianNationalId.tryParse(digits)!.checkDigitMatches;
    final winner = votes.keys.reduce((a, b) {
      final byVotes = votes[a]!.compareTo(votes[b]!);
      if (byVotes != 0) return byVotes > 0 ? a : b;
      if (checks(a) != checks(b)) return checks(a) ? a : b;
      return confidence[a]! >= confidence[b]! ? a : b;
    });
    return FieldResult.read(
      EgyptianNationalId.tryParse(winner)!,
      confidence: confidence[winner]! / votes[winner]!,
      votes: votes[winner]!,
      reads: reads.length,
    );
  }

  /// Splits tokens on `/` so a date printed on the same row (as on the back)
  /// cannot glue onto the number.
  static List<List<String>> _splitOnSlash(List<String> tokens) {
    final parts = <List<String>>[[]];
    for (final t in tokens) {
      if (t == '/') {
        parts.add([]);
      } else {
        parts.last.add(t);
      }
    }
    return parts;
  }
}

/// Decodes an encoded image and returns the [cardRegion] of it, scaled to
/// [cardWidth] by [cardHeight]. [cardRegion] is in fractions (0 to 1) of the
/// decoded image, which is how Flutter displays it.
Future<RgbaImage> decodeCard(
  Uint8List bytes, {
  ui.Rect cardRegion = const ui.Rect.fromLTWH(0, 0, 1, 1),
  int cardWidth = 1280,
  int? cardHeight,
}) async {
  final height =
      cardHeight ?? (cardWidth / EgyptianIdLayout.cardAspectRatio).round();
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final descriptor = await ui.ImageDescriptor.encoded(buffer);
  final regionWidth = math.max(1.0, cardRegion.width * descriptor.width);
  final target = math.min(
    descriptor.width,
    (descriptor.width * cardWidth / regionWidth).ceil(),
  );
  final codec = await descriptor.instantiateCodec(targetWidth: target);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  final full = RgbaImage(
    image.width,
    image.height,
    data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
  image.dispose();
  codec.dispose();
  descriptor.dispose();
  buffer.dispose();

  final rect = PixelRect(
    (cardRegion.left * full.width).round(),
    (cardRegion.top * full.height).round(),
    (cardRegion.width * full.width).round(),
    (cardRegion.height * full.height).round(),
  );
  return Isolate.run(() => resizeBilinear(crop(full, rect), cardWidth, height));
}
