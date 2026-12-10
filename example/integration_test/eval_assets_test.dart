// Batch evaluation over local images, for development only.
//
// Put images in example/assets/eval/ (git-ignored, never published), add
// `- assets/eval/` to the example's assets for the run, then:
//
//   cd example && flutter test integration_test/eval_assets_test.dart -d <device>
//
// Each image is read as a front and as a back, with every recognizer, on the
// full frame (no crop). One `EVAL_ROW:{json}` line is printed per image and
// recognizer. The rows contain the values read, so post-process them into a
// local file rather than sharing the raw log.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:integration_test/integration_test.dart';

final Map<String, OcrModels> _models = {
  'egy': OcrModels.bundled,
  'stock': OcrModels(
    detector: OcrModels.bundled.detector,
    recognizer: const OrtModelSource.asset(
      'assets/models/rec_arabic_ppocrv5_official_v1.onnx',
    ),
    dictionaryAsset: OcrModels.bundled.dictionaryAsset,
  ),
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('evaluate local images', (tester) async {
    await tester.runAsync(() async {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final keys = manifest
          .listAssets()
          .where((k) => k.startsWith('assets/eval/'))
          .toList()
        ..sort();
      if (keys.isEmpty) {
        // ignore: avoid_print
        print('EVAL_NONE: no images under assets/eval/');
        return;
      }
      for (final model in _models.entries) {
        final reader = await EgyptianIdReader.create(models: model.value);
        try {
          for (final key in keys) {
            final bytes = (await rootBundle.load(key)).buffer.asUint8List();
            final front = await reader.readFront(bytes);
            final back = await reader.readBack(bytes);
            final f = front.nationalId.value;
            final b = back.nationalId.value;
            // ignore: avoid_print
            print('EVAL_ROW:${jsonEncode({
                  'image': key.split('/').last,
                  'model': model.key,
                  'titleFound': front.titleFound,
                  'frontNid': f?.digits,
                  'frontNidCheck': f?.checkDigitMatches,
                  'frontVotes': front.nationalId.votes,
                  'frontRaw': front.nationalId.raw,
                  'backNid': b?.digits,
                  'backNidCheck': b?.checkDigitMatches,
                  'first': front.firstName.value,
                  'second': front.secondName.value,
                  'third': front.thirdName.value,
                  'nameLines': front.nameLines,
                  'frontMs': front.elapsed.inMilliseconds,
                  'backMs': back.elapsed.inMilliseconds,
                })}');
          }
        } finally {
          await reader.dispose();
        }
      }
    });
  });
}
