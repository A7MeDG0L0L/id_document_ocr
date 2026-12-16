import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../engine/arabic_text.dart';
import '../../engine/ctc_decoder.dart';
import '../../engine/db_postprocess.dart';
import '../../engine/image_ops.dart';
import '../../engine/paddle_ocr_engine.dart';
import '../../native/image_decoder.dart';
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
    nameBlock: ui.Rect.fromLTWH(0.38, 0.23, 0.62, 0.25),
    frontNationalId: ui.Rect.fromLTRB(0.40, 0.68, 1.0, 0.97),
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

  /// This result with [value] as its number, read in [elapsed] in all.
  EgyptianIdFront withNationalId(
    FieldResult<EgyptianNationalId> value, {
    Duration? elapsed,
  }) =>
      EgyptianIdFront(
        nationalId: value,
        firstName: firstName,
        secondName: secondName,
        thirdName: thirdName,
        nameLines: nameLines,
        titleFound: titleFound,
        elapsed: elapsed ?? this.elapsed,
      );
}

/// What was read from the back of the card.
@immutable
class EgyptianIdBack {
  /// Creates a back result.
  const EgyptianIdBack({
    required this.nationalId,
    required this.elapsed,
    this.titleFound = false,
  });

  /// The national ID number. Read only when it passed validation.
  final FieldResult<EgyptianNationalId> nationalId;

  /// Whether the front's printed title was found on this photo: the front
  /// was shown instead of the back. Found only when the reader finds fields
  /// by content.
  final bool titleFound;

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
  factory EgyptianIdResult.merge(EgyptianIdFront front,
      [EgyptianIdBack? back]) {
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
      id = f.isRead ? f : b!;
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
  EgyptianIdReader._(this._engine, this.layout, this.findFieldsByContent,
      {bool ownsEngine = true})
      : _ownsEngine = ownsEngine;

  /// A reader on [engine], models you have already loaded: for example the
  /// engine you also run on camera frames to find the card, so the models
  /// are loaded once. The reader doesn't own [engine]: its [dispose] leaves
  /// it open, so dispose [engine] yourself once nothing uses it.
  factory EgyptianIdReader.withEngine(
    PaddleOcrEngine engine, {
    EgyptianIdLayout layout = EgyptianIdLayout.standard,
    bool findFieldsByContent = true,
  }) =>
      EgyptianIdReader._(engine, layout, findFieldsByContent,
          ownsEngine: false);

  final PaddleOcrEngine _engine;

  /// Whether [dispose] releases [_engine]: false for
  /// [EgyptianIdReader.withEngine].
  final bool _ownsEngine;

  /// The field layout in use.
  final EgyptianIdLayout layout;

  /// Whether fields are found by what they contain (the 14-digit row, the
  /// title, the lines between them) on the whole card, so a card that sits
  /// off-centre in the crop still reads. [layout]'s boxes are the fallback.
  final bool findFieldsByContent;

  /// Loads the models. Reuse one reader for many cards; loading takes a moment.
  static Future<EgyptianIdReader> create({
    OcrModels models = OcrModels.bundled,
    EgyptianIdLayout layout = EgyptianIdLayout.standard,
    int? threads,
    bool findFieldsByContent = true,
  }) async {
    final engine =
        await PaddleOcrEngine.create(models: models, threads: threads);
    return EgyptianIdReader._(engine, layout, findFieldsByContent);
  }

  /// Reads the front from an encoded image (JPEG, PNG, ...). The result's
  /// `elapsed` includes decoding.
  Future<EgyptianIdFront> readFront(
    Uint8List imageBytes, {
    ui.Rect cardRegion = const ui.Rect.fromLTWH(0, 0, 1, 1),
  }) async {
    final watch = Stopwatch()..start();
    final card = await decodeCard(
      imageBytes,
      cardRegion: cardRegion,
      cardWidth: layout.cardWidth,
      cardHeight: layout.cardHeight,
    );
    return _readFront(card, watch);
  }

  /// Reads the back from an encoded image (JPEG, PNG, ...). The result's
  /// `elapsed` includes decoding.
  Future<EgyptianIdBack> readBack(
    Uint8List imageBytes, {
    ui.Rect cardRegion = const ui.Rect.fromLTWH(0, 0, 1, 1),
  }) async {
    final watch = Stopwatch()..start();
    final card = await decodeCard(
      imageBytes,
      cardRegion: cardRegion,
      cardWidth: layout.cardWidth,
      cardHeight: layout.cardHeight,
    );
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
    final found = findFieldsByContent ? await _locateFront(card) : null;
    return _readFrontByBoxes(
      card,
      watch,
      found?.frame,
      found?.number,
      titleFound: found?.titleFound ?? false,
      numberAnchor: found?.numberRect,
    );
  }

  /// Reads the front from [layout]'s boxes, placed on the card where [frame]
  /// says the card is (or where [layout] expects it).
  Future<EgyptianIdFront> _readFrontByBoxes(
    RgbaImage card,
    Stopwatch watch,
    _CardFrame? frame,
    _Segment? numberRow, {
    bool titleFound = false,
    PixelRect? numberAnchor,
  }) async {
    // The anchor search already read the title when it found it.
    if (!titleFound) {
      final titleLines =
          await _engine.readLines(_box(card, layout.title, frame));
      titleFound = titleLines.any((l) => _titleWords.any(l.text.contains));
    }

    var nameRect = _boxRect(card, layout.nameBlock, frame);
    var nameLines = await _engine.readLines(crop(card, nameRect),
        linePadding: _linePadding);
    // The anchors missed the subtitle, yet the name box read it: the box sits
    // on the header, as when the card fills less of the crop than the frame
    // assumed (its size comes from both anchors only). Place the card from
    // the subtitle read here and the number row, and read the names there.
    if (!titleFound) {
      final subtitle = nameLines.where((l) => looksLikeSubtitle(l.text));
      if (subtitle.isNotEmpty) {
        final t = subtitle.first.textRect ?? subtitle.first.rect;
        final placed = _CardFrame.fromAnchors(
          card.width,
          card.height,
          title: PixelRect(
              nameRect.left + t.left, nameRect.top + t.top, t.width, t.height),
          number: numberAnchor,
        );
        if (placed != null) {
          // Kept only when it holds more confident name lines than the box
          // as first placed: a box that already holds both lines stays.
          final placedRect = _boxRect(card, layout.nameBlock, placed);
          final placedLines = await _engine.readLines(crop(card, placedRect),
              linePadding: _linePadding);
          final kept = _nameEvidence(placedLines) > _nameEvidence(nameLines);
          debugLog?.call('names placed from the subtitle, '
              'scale ${placed.scale.toStringAsFixed(2)}, '
              '${kept ? 'kept' : 'not better'}');
          if (kept) {
            nameRect = placedRect;
            nameLines = placedLines;
          }
        }
      }
    }
    final usable = [
      for (final l in nameLines)
        if (!isHeaderLine(l.text) &&
            cleanArabicName(l.text).replaceAll(' ', '').length >= 2)
          l,
    ];
    // The father's line read as the first (the first name's own line was
    // missed): three names or more on the first line, and what follows is
    // not a name line (the address, or marks). Keep it alone, as line 2,
    // and look for the first name above it. When what follows is a name
    // line, nothing moves (the first name is left unread below).
    if (usable.length >= 2 &&
        looksLikeFathersLine(usable.first.text) &&
        !looksLikeNameLine(usable[1].text)) {
      debugLog?.call('names fathers-line moved');
      usable.removeRange(1, usable.length);
    }
    // Only the second line found (several name units): the detector often
    // misses a short first name. Read the band one line above it directly.
    if (usable.length == 1 && splitNameUnits(usable.first.text).length >= 2) {
      final first = await _readLineAbove(card, nameRect, usable.first);
      if (first != null) usable.insert(0, first);
    }
    final parsed = parseEgyptianName([for (final l in usable) l.text]);
    // A first name is one name, or two («نور الهدى»). Three or more is
    // another line (the father's) read as the first: leave it unread rather
    // than fill it in wrong.
    final first = parsed.first != null && looksLikeFathersLine(parsed.first!)
        ? null
        : parsed.first;
    if (first == null && parsed.first != null) {
      debugLog?.call('names first of 3+ names left unread');
    }
    final firstConfidence = usable.isEmpty ? 0.0 : usable.first.confidence;
    final restConfidence =
        usable.length > 1 ? usable[1].confidence : firstConfidence;

    // The number: the row the anchors found, else the layout's generous box
    // where a card that fills the crop has it, else that box moved with the
    // card. Each source must agree with itself (see minNationalIdVotes).
    var nationalId = const FieldResult<EgyptianNationalId>.unread();
    if (numberRow != null) {
      nationalId = await _voteNationalId(
        crop(card, numberRow.rect),
        [(numberRow.tokens, numberRow.confidence)],
      );
    }
    if (!nationalId.isRead) {
      final byBox =
          await _readNationalId(_box(card, layout.frontNationalId, null));
      if (byBox.isRead || nationalId.raw == null) nationalId = byBox;
    }
    if (!nationalId.isRead && frame != null) {
      final moved =
          await _readNationalId(_box(card, layout.frontNationalId, frame));
      if (moved.isRead) nationalId = moved;
    }

    return EgyptianIdFront(
      nationalId: nationalId,
      firstName: _name(first, firstConfidence),
      secondName: _name(parsed.second, restConfidence),
      thirdName: _name(parsed.third, restConfidence),
      nameLines: [for (final l in nameLines) l.text],
      titleFound: titleFound,
      elapsed: watch.elapsed,
    );
  }

  Future<EgyptianIdBack> _readBack(RgbaImage card, Stopwatch watch) async {
    card = await _toCardSize(card);
    var titleFound = false;
    if (findFieldsByContent) {
      // Only the upper rows matter here (the title and the number print
      // there): rows further down are not read.
      final segments = await _readSegments(card, maxCenterY: 0.55);
      titleFound = segments.any((s) =>
          s.rect.centerY < 0.45 * card.height &&
          _titleWords.any(s.text.contains));
      final row = _numberRow(segments, card.height, upperHalf: true);
      if (row != null) {
        final nationalId = await _voteNationalId(
          crop(card, row.rect),
          [(row.tokens, row.confidence)],
          splitOnSlash: true,
        );
        if (nationalId.isRead) {
          return EgyptianIdBack(
            nationalId: nationalId,
            elapsed: watch.elapsed,
            titleFound: titleFound,
          );
        }
      }
    }
    final nationalId = await _readNationalId(
      _region(card, layout.backNationalId),
      splitOnSlash: true,
    );
    return EgyptianIdBack(
      nationalId: nationalId,
      elapsed: watch.elapsed,
      titleFound: titleFound,
    );
  }

  /// Every text row on the card whose padded middle is above [maxCenterY] (a
  /// share of its height), recognized, top to bottom. Boxes far apart on one row
  /// (the birth date beside the number) stay separate rows.
  Future<List<_Segment>> _readSegments(
    RgbaImage card, {
    double maxCenterY = 1,
  }) async {
    final boxes = await _engine.detect(card);
    final rows = groupIntoLines(boxes, maxGap: 2.0);
    final segments = <_Segment>[];
    for (final rect in rows) {
      // Specks and single marks are not text rows.
      if (rect.height < card.height * 0.02 || rect.width < rect.height) {
        continue;
      }
      final padded = padRect(rect, 0.15, card.width, card.height);
      if (padded.centerY >= maxCenterY * card.height) continue;
      final ctc = await _engine.recognize(crop(card, padded));
      segments.add(_Segment(
        padded,
        foldPresentationForms(visualToLogical(ctc.tokens).join()),
        ctc.tokens,
        ctc.confidence,
        ctc.tokens.where((t) => digitValue(t) != null).length,
      ));
    }
    return segments;
  }

  /// The row holding the 14-digit number: the most digits (at least 10), in
  /// the lower half of the front or the upper half of the back.
  static _Segment? _numberRow(
    List<_Segment> segments,
    int height, {
    required bool upperHalf,
  }) {
    _Segment? best;
    for (final s in segments) {
      final y = s.rect.centerY;
      final inHalf = upperHalf ? y < 0.55 * height : y > 0.45 * height;
      if (!inHalf || s.digits < 10) continue;
      if (best == null || s.digits > best.digits) best = s;
    }
    return best;
  }

  /// Where the card sits in [card] (the crop), from two printed anchors:
  /// the title's second line and the 14-digit row. Null when neither is found
  /// (the boxes then go where [layout] expects them).
  Future<
      ({
        _CardFrame? frame,
        _Segment? number,
        PixelRect? numberRect,
        bool titleFound,
      })> _locateFront(
    RgbaImage card,
  ) async {
    final w = card.width;
    final h = card.height;
    final rows = [
      for (final rect
          in groupIntoLines(await _engine.detect(card), maxGap: 2.0))
        if (rect.height >= h * 0.02 && rect.width >= rect.height) rect,
    ];
    _Segment? number;
    PixelRect? numberRect; // unpadded, as the anchor constants were measured
    PixelRect? title;
    // The title's second line, in plain type (the first is calligraphy that
    // rarely reads): the topmost upper row that reads as it. Read top down,
    // the first match is it, and the rows below it (the names) aren't read.
    for (final rect in rows) {
      if (rect.centerY / h >= 0.40) continue;
      final ctc =
          await _engine.recognize(crop(card, padRect(rect, 0.15, w, h)));
      final text = foldPresentationForms(visualToLogical(ctc.tokens).join());
      if (_subtitleWords.any(text.contains) || looksLikeSubtitle(text)) {
        title = rect;
        break;
      }
    }
    // The number, read bottom up where it prints: the first wide lower row
    // with 14 digits or more ends the search, so the address above it isn't
    // read. Else the lower row with the most digits (at least 10; a tie goes
    // to the upper row). A 14-digit row below the card's own (possible only
    // with something besides the card in the crop) now wins over it.
    for (final rect in rows.reversed) {
      if (rect.centerY / h <= 0.45 || rect.width <= 0.25 * w) continue;
      final padded = padRect(rect, 0.15, w, h);
      final ctc = await _engine.recognize(crop(card, padded));
      final digits = ctc.tokens.where((t) => digitValue(t) != null).length;
      if (digits >= 10 && digits >= (number?.digits ?? 0)) {
        number = _Segment(padded, '', ctc.tokens, ctc.confidence, digits);
        numberRect = rect;
      }
      if (digits >= 14) break;
    }
    debugLog?.call('anchors w=$w h=$h '
        'title=${title == null ? '-' : '${title.left},${title.top},${title.right},${title.bottom}'} '
        'number=${numberRect == null ? '-' : '${numberRect.left},${numberRect.top},${numberRect.right},${numberRect.bottom}'}');
    return (
      frame: _CardFrame.fromAnchors(w, h, title: title, number: numberRect),
      number: number,
      numberRect: numberRect,
      titleFound: title != null,
    );
  }

  /// Recognizes the band just above [second] (a line read from [region], a
  /// rectangle of [card]): the first name's line, when the detector missed
  /// it. The band may reach above [region], where a card placed a little low
  /// in the crop has the first name.
  Future<RecognizedLine?> _readLineAbove(
    RgbaImage card,
    PixelRect region,
    RecognizedLine second,
  ) async {
    // Sized from line 2's own text: its padded rect can be cut short where
    // it touches the name box's edge.
    final padded = second.rect;
    final r = second.textRect ??
        PixelRect(
          padded.left,
          padded.top +
              (padded.height * _linePadding / (1 + 2 * _linePadding)).round(),
          padded.width,
          (padded.height / (1 + 2 * _linePadding)).round(),
        );
    final lineHeight = r.height.toDouble();
    if (lineHeight <= 0) return null;
    final lineTop = region.top + r.top;
    final bandTop = lineTop - 1.35 * lineHeight;
    // A band reaching above the card would read a first name cut by the
    // card's edge; leave it unread.
    if (bandTop < -0.1 * lineHeight) {
      debugLog?.call('above clipped');
      return null;
    }
    final top = math.max(0, bandTop.round());
    final bottom = (lineTop + 0.05 * lineHeight).round();
    final right = region.left + padded.right;
    final left = math.max(region.left, (right - 10 * lineHeight).round());
    final band = PixelRect(left, top, right - left, bottom - top)
        .clampTo(card.width, card.height);
    if (band.width <= 0 || band.height < 0.8 * lineHeight) {
      debugLog?.call('above clipped');
      return null;
    }
    // The name is right-aligned with the line below it: anything found that
    // ends further left than this is the patterned background.
    final maxEndGap = 2 * lineHeight;
    // Recognizing the whole band reads the patterned background beside the
    // name as extra letters. Find the word in it first and read only that.
    final bandImage = crop(card, band);
    final words = [
      for (final b in await _engine.detect(bandImage))
        if (b.rect.height >= 0.4 * lineHeight &&
            b.rect.centerY > 0.2 * band.height &&
            b.rect.centerY < 0.8 * band.height)
          b,
    ];
    final rows = [
      for (final row in groupIntoLines(words, maxGap: 1.5))
        if (band.width - row.right <= maxEndGap) row,
    ];
    final PixelRect wordRect;
    if (rows.isNotEmpty) {
      final word = rows.reduce((a, b) => a.right >= b.right ? a : b);
      wordRect = padRect(word, _linePadding, band.width, band.height);
    } else {
      // The detector often misses this short line altogether. Then the
      // recognizer finds it: its right-most run of letters, ending at the
      // band's right edge, is the name.
      final run = rightmostTokenRun(
        await _engine.recognize(bandImage),
        band.width,
        maxGap: lineHeight,
        maxEndGap: maxEndGap,
        counts: (t) => foldPresentationForms(t).runes.any(isArabicLetter),
      );
      if (run == null) {
        debugLog?.call('above nobox');
        return null;
      }
      final pad = (0.5 * lineHeight).round();
      final left = math.max(0, run.$1 - pad);
      wordRect = PixelRect(left, 0, band.width - left, band.height);
    }
    final ctc = await _engine.recognize(crop(bandImage, wordRect));
    final text = foldPresentationForms(visualToLogical(ctc.tokens).join());
    final reason = recoveredFirstNameRejection(text, second.text);
    if (reason != null) {
      debugLog?.call('above rejected $reason');
      return null;
    }
    debugLog?.call('above accepted conf=${ctc.confidence.toStringAsFixed(3)}');
    return RecognizedLine(
      PixelRect(
          band.left + wordRect.left - region.left,
          band.top + wordRect.top - region.top,
          wordRect.width,
          wordRect.height),
      text,
      ctc.tokens,
      ctc.confidence,
    );
  }

  /// How many of [lines] read like confident name lines, up to the two a
  /// card has: not the header, two letters or more, confidence 0.5 or more.
  static int _nameEvidence(List<RecognizedLine> lines) => math.min(
        2,
        lines
            .where((l) =>
                l.confidence >= 0.5 &&
                !isHeaderLine(l.text) &&
                cleanArabicName(l.text).replaceAll(' ', '').length >= 2)
            .length,
      );

  /// Whether a name block's first line is really the father's line (father,
  /// grandfather and family: three names or more). A first name is one name,
  /// or two («نور الهدى»), so two names are still taken as the first name.
  @visibleForTesting
  static bool looksLikeFathersLine(String line) =>
      splitNameUnits(line).length >= 3;

  /// Whether [line] reads as a line of names: two names or more, none a
  /// lone letter.
  @visibleForTesting
  static bool looksLikeNameLine(String line) {
    final units = splitNameUnits(line);
    return units.length >= 2 && units.every((u) => u.length >= 2);
  }

  /// Why a first name read from above line 2 ([lineBelow]) is not taken, or
  /// null when it is. It must be one name (a compound counts as one), with no
  /// lone letter beside it (a stray mark of the background), not a bare
  /// compound word, not the card's title and not a name of the line below.
  /// A wrong pre-filled name is worse than an empty one.
  @visibleForTesting
  static String? recoveredFirstNameRejection(String text, String lineBelow) {
    final words = cleanArabicName(text).split(' ').where((w) => w.isNotEmpty);
    if (words.join().length < 2) return 'letters';
    if (isHeaderLine(text)) return 'header';
    if (words.any((w) => w.length == 1)) return 'lone-letter';
    final units = splitNameUnits(text);
    if (units.length != 1) return 'units=${units.length}';
    if (_bareCompoundWords.contains(units.single)) return 'compound-word';
    if (splitNameUnits(lineBelow).contains(units.single)) return 'repeat';
    return null;
  }

  static const Set<String> _bareCompoundWords = {
    'عبد',
    'ابو',
    'أبو',
    'الله',
    'الدين',
  };

  /// [r] (fractions of a card) as pixels of [card], moved and scaled by
  /// [frame].
  static RgbaImage _box(RgbaImage card, ui.Rect r, _CardFrame? frame) =>
      crop(card, _boxRect(card, r, frame));

  /// Where [_box] crops: [r] placed on [card] by [frame].
  static PixelRect _boxRect(RgbaImage card, ui.Rect r, _CardFrame? frame) {
    final f = frame ?? _CardFrame.identity;
    final w = card.width * f.scale;
    final h = card.height * f.scale;
    return PixelRect(
      (f.left + r.left * w).round(),
      (f.top + r.top * h).round(),
      (r.width * w).round(),
      (r.height * h).round(),
    ).clampTo(card.width, card.height);
  }

  /// Reads of the number that must agree on it (of up to four).
  static const int minNationalIdVotes = 2;

  /// How much each name line is padded, above and below, before it is
  /// recognized (a fraction of its height).
  static const double _linePadding = 0.15;

  /// Logs the anchors found, for tuning. Development only.
  @visibleForTesting
  static void Function(String message)? debugLog;

  /// Releases the models, unless the reader was made with
  /// [EgyptianIdReader.withEngine]: that engine stays open for its owner.
  Future<void> dispose() async {
    if (_ownsEngine) await _engine.dispose();
  }

  static const List<String> _subtitleWords = ['بطاقة', 'تحقيق', 'الشخصية'];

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
  /// and both) until a valid 14-digit number has [minNationalIdVotes] votes.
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
    return _voteNationalId(
      lineImage,
      [if (best != null) (best.visualTokens, best.confidence)],
      splitOnSlash: splitOnSlash,
    );
  }

  /// Reads the number row [lineImage] several ways (as found, stretched
  /// sideways, with CLAHE, and both), stopping once a valid 14-digit number
  /// has [minNationalIdVotes] votes; if several do, the most votes, then the
  /// higher confidence. [firstReads] are reads already made of it.
  Future<FieldResult<EgyptianNationalId>> _voteNationalId(
    RgbaImage lineImage,
    List<(List<String>, double)> firstReads, {
    bool splitOnSlash = false,
  }) async {
    final variants = await Isolate.run(() {
      final contrast = clahe(lineImage);
      return [
        stretchHorizontal(lineImage, 1.5),
        contrast,
        stretchHorizontal(contrast, 1.5),
      ];
    });

    final reads = <(List<String>, double)>[...firstReads];
    // Each variant costs a model run: once a valid number has the votes it
    // needs, the rest are not read.
    bool settled() {
      final counts = <String, int>{};
      for (final (tokens, _) in reads) {
        for (final part in splitOnSlash ? _splitOnSlash(tokens) : [tokens]) {
          for (final candidate in nationalIdCandidates(part).toSet()) {
            if (EgyptianNationalId.tryParse(candidate) == null) continue;
            final n = counts[candidate] = (counts[candidate] ?? 0) + 1;
            if (n >= minNationalIdVotes) return true;
          }
        }
      }
      return false;
    }

    for (final variant in variants) {
      if (settled()) break;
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
        // What the reads saw: a full candidate, else the longest digit run
        // (a number partly read still shows as one).
        final seen = candidates.isNotEmpty
            ? candidates.first
            : part.map(digitValue).whereType<int>().join();
        if (seen.isNotEmpty && (raw == null || seen.length > raw.length)) {
          raw = seen;
        }
        for (final candidate in candidates.toSet()) {
          if (EgyptianNationalId.tryParse(candidate) == null) continue;
          votes[candidate] = (votes[candidate] ?? 0) + 1;
          confidence[candidate] = (confidence[candidate] ?? 0) + conf;
        }
      }
    }
    // A number only one read produced is not trusted: every wrong number
    // that passed the check digit in testing came from a single read.
    votes.removeWhere((_, count) => count < minNationalIdVotes);
    if (votes.isEmpty) {
      return FieldResult<EgyptianNationalId>.unread(raw: raw);
    }
    // Most votes wins (every candidate already passed the check digit), then
    // the higher confidence.
    final winner = votes.keys.reduce((a, b) {
      final byVotes = votes[a]!.compareTo(votes[b]!);
      if (byVotes != 0) return byVotes > 0 ? a : b;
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
///
/// Decodes with [decodeRgba]: on the CPU on Android, never on the GPU.
Future<RgbaImage> decodeCard(
  Uint8List bytes, {
  ui.Rect cardRegion = const ui.Rect.fromLTWH(0, 0, 1, 1),
  int cardWidth = 1280,
  int? cardHeight,
}) async {
  final height =
      cardHeight ?? (cardWidth / EgyptianIdLayout.cardAspectRatio).round();
  // The upright width, from the header only: no pixels are decoded here.
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  final int uprightWidth;
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    uprightWidth = descriptor.width;
    descriptor.dispose();
  } finally {
    buffer.dispose();
  }
  final regionWidth = math.max(1.0, cardRegion.width * uprightWidth);
  final target = math.min(
    uprightWidth,
    (uprightWidth * cardWidth / regionWidth).ceil(),
  );
  final full = await decodeRgba(bytes, targetWidth: target);

  final rect = PixelRect(
    (cardRegion.left * full.width).round(),
    (cardRegion.top * full.height).round(),
    (cardRegion.width * full.width).round(),
    (cardRegion.height * full.height).round(),
  );
  return Isolate.run(() => resizeBilinear(crop(full, rect), cardWidth, height));
}

/// One recognized text row of the card.
class _Segment {
  const _Segment(
      this.rect, this.text, this.tokens, this.confidence, this.digits);

  final PixelRect rect;
  final String text;
  final List<String> tokens;
  final double confidence;
  final int digits;
}

/// Where the card sits in a crop: its top-left corner in pixels and its size
/// as a share of the crop's.
class _CardFrame {
  const _CardFrame(this.left, this.top, this.scale);

  static const identity = _CardFrame(0, 0, 1);

  // Where the anchors print on a card that fills the crop (fractions of the
  // card): medians over 84 labeled real cards (the 10th-90th percentile
  // spread is about 0.03 for each).
  static const _titleTop = 0.128;
  static const _numberTop = 0.763;
  static const _numberRight = 0.970;

  final double left;
  final double top;
  final double scale;

  /// The frame from the anchors found, or null when it would be implausible.
  static _CardFrame? fromAnchors(
    int width,
    int height, {
    PixelRect? title,
    PixelRect? number,
  }) {
    if (number == null && title == null) return null;
    var scale = 1.0;
    if (number != null && title != null) {
      scale = (number.top - title.top) / ((_numberTop - _titleTop) * height);
    }
    final top = number != null
        ? number.top - _numberTop * height * scale
        : title!.top - _titleTop * height * scale;
    final left =
        number != null ? number.right - _numberRight * width * scale : 0.0;
    final plausible = scale > 0.6 &&
        scale < 1.4 &&
        left.abs() < 0.3 * width &&
        top.abs() < 0.3 * height;
    if (!plausible) return null;
    // Within the anchors' own spread of an aligned card: leave the boxes be.
    final aligned = (scale - 1).abs() < 0.06 &&
        left.abs() < 0.03 * width &&
        top.abs() < 0.03 * height;
    return aligned ? null : _CardFrame(left, top, scale);
  }
}
