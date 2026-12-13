// Batch evaluation over local images, for development only.
//
// Put images in example/assets/eval/ (git-ignored, never published), add
// `- assets/eval/` to the example's assets for the run, then:
//
//   cd example && flutter test integration_test/eval_assets_test.dart -d <device>
//
// Optional `assets/eval/regions.json` gives, per image file name, the card's
// box in the photo and its side, as a camera guide frame would:
//   {"img_001.jpg": {"box": [x0, y0, x1, y1], "side": "front"}, ...}
// (fractions of the photo; side is front, back or unknown). Without it every
// image is read whole, as a front and as a back.
//
// Dart defines:
//   EVAL_MODELS  comma list of recognizers: stock (bundled), egy; default:
//                both.
//   EVAL_CROPS   comma list of crops: tight (the box), loose (the box grown by
//                6% a side, like a guide frame held a little far), full (the
//                whole photo), left8/right8/up8/down8 (the box moved 8% of the
//                card, cutting part of it off); default: tight,loose with
//                regions, else full.
//
// One `EVAL_ROW:{json}` line is printed per image, recognizer and crop. The
// rows contain the values read, so post-process them into a local file rather
// than sharing the raw log.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:integration_test/integration_test.dart';

final Map<String, OcrModels> _allModels = {
  // The bundled PaddleOCR PP-OCRv5 Arabic recognizer.
  'stock': OcrModels.bundled,
  // EGY-OCR's fine-tune of it, kept in the example for comparison.
  'egy': OcrModels(
    detector: OcrModels.bundled.detector,
    recognizer: const OrtModelSource.asset(
      'assets/models/rec_arabic_egyocr_v1.onnx',
    ),
    dictionaryAsset: OcrModels.bundled.dictionaryAsset,
  ),
};

const _modelsDefine = String.fromEnvironment('EVAL_MODELS');

const _cropsDefine = String.fromEnvironment('EVAL_CROPS');

List<String> _list(String define) =>
    define.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

Rect? _crop(String crop, List<num>? box) {
  if (crop == 'full' || box == null) return null;
  var r = Rect.fromLTRB(box[0].toDouble(), box[1].toDouble(), box[2].toDouble(),
      box[3].toDouble());
  if (crop == 'loose') {
    final dx = r.width * 0.06;
    final dy = r.height * 0.06;
    r = Rect.fromLTRB(r.left - dx, r.top - dy, r.right + dx, r.bottom + dy);
  }
  // A card held off-centre in the guide frame: the frame is moved by 8% of
  // the card, so part of the card is cut off on one side.
  const shifts = {
    'left8': Offset(-0.08, 0),
    'right8': Offset(0.08, 0),
    'up8': Offset(0, -0.08),
    'down8': Offset(0, 0.08),
    'left4': Offset(-0.04, 0),
    'right4': Offset(0.04, 0),
    'up4': Offset(0, -0.04),
    'down4': Offset(0, 0.04),
  };
  // "m10..." crops: the app's crop, 10% of the card wider than the guide
  // frame on every side, then (m10_left8 ...) the card held off-centre.
  final m = RegExp(r'^m(\d\d)_?').firstMatch(crop);
  final margin = m == null ? 0.0 : int.parse(m.group(1)!) / 100;
  final name = m == null ? crop : crop.substring(m.end);
  if (margin > 0) {
    final dx = r.width * margin;
    final dy = r.height * margin;
    r = Rect.fromLTRB(r.left - dx, r.top - dy, r.right + dx, r.bottom + dy);
  }
  final shift = shifts[name];
  if (shift != null) {
    final card = r.width / (1 + 2 * margin);
    final cardH = r.height / (1 + 2 * margin);
    r = r.shift(Offset(shift.dx * card, shift.dy * cardH));
  }
  return Rect.fromLTRB(math.max(0, r.left), math.max(0, r.top),
      math.min(1, r.right), math.min(1, r.bottom));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('evaluate local images', (tester) async {
    await tester.runAsync(() async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final keys = manifest
          .listAssets()
          .where((k) => k.startsWith('assets/eval/') && !k.endsWith('.json'))
          .toList()
        ..sort();
      if (keys.isEmpty) {
        // ignore: avoid_print
        print('EVAL_NONE: no images under assets/eval/');
        return;
      }
      Map<String, dynamic> regions = const {};
      if (manifest.listAssets().contains('assets/eval/regions.json')) {
        regions =
            jsonDecode(await rootBundle.loadString('assets/eval/regions.json'))
                as Map<String, dynamic>;
      }
      final models =
          _modelsDefine.isEmpty ? ['stock', 'egy'] : _list(_modelsDefine);
      final crops = _cropsDefine.isEmpty
          ? (regions.isEmpty ? ['full'] : ['tight', 'loose'])
          : _list(_cropsDefine);
      final debug = <String>[];
      EgyptianIdReader.debugLog = debug.add;
      for (final modelName in models) {
        // "<recognizer>_boxes" reads from the layout's fixed boxes only.
        final boxes = modelName.endsWith('_boxes');
        final reader = await EgyptianIdReader.create(
          models: _allModels[modelName.replaceAll('_boxes', '')]!,
          findFieldsByContent: !boxes,
        );
        try {
          for (final key in keys) {
            final name = key.split('/').last;
            final bytes = (await rootBundle.load(key)).buffer.asUint8List();
            final info = regions[name] as Map<String, dynamic>?;
            final box = (info?['box'] as List?)?.cast<num>();
            final side = (info?['side'] as String?) ?? 'unknown';
            for (final crop in crops) {
              final region =
                  _crop(crop, box) ?? const Rect.fromLTWH(0, 0, 1, 1);
              final row = <String, Object?>{
                'image': name,
                'model': modelName,
                'crop': crop,
                'side': side,
              };
              if (side != 'back') {
                final front = await reader.readFront(bytes, cardRegion: region);
                final f = front.nationalId.value;
                row.addAll({
                  'titleFound': front.titleFound,
                  'frontNid': f?.digits,
                  'frontNidCheck': f?.checkDigitMatches,
                  'frontVotes': front.nationalId.votes,
                  'frontRaw': front.nationalId.raw,
                  'first': front.firstName.value,
                  'second': front.secondName.value,
                  'third': front.thirdName.value,
                  'nameLines': front.nameLines,
                  'frontMs': front.elapsed.inMilliseconds,
                  'anchors': debug.join(' | '),
                });
                debug.clear();
              }
              if (side != 'front') {
                final back = await reader.readBack(bytes, cardRegion: region);
                final b = back.nationalId.value;
                row.addAll({
                  'backNid': b?.digits,
                  'backNidCheck': b?.checkDigitMatches,
                  'backRaw': back.nationalId.raw,
                  'backMs': back.elapsed.inMilliseconds,
                });
              }
              // ignore: avoid_print
              print('EVAL_ROW:${jsonEncode(row)}');
            }
          }
        } finally {
          await reader.dispose();
        }
      }
    });
  });
}
