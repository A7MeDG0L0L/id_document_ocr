# id_document_ocr

On-device OCR for identity documents. Version 0.1 reads the **Egyptian national ID card**:
- the Arabic name (first, second and third name);
- the 14-digit national number, which is checked before it is returned.

The reader runs [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) models on
[ONNX Runtime](https://onnxruntime.ai). Images and results never leave the device. There is no network call, no
cloud service and no telemetry; ONNX Runtime is pinned to 1.28.0, before telemetry was added.

> **Status: development preview (0.1.0-dev).**
> - Android (minSdk 24) and iOS (15.1 and later).
> - Measured on 93 labeled photos of real card fronts (87 with a legible number, 86 with legible names), each read
>   with the card's crop grown by 5% a side, as a camera guide frame gives it: the national ID number is right on
>   95% and **never wrong** (it is left unread instead); the first name is right on 94%, all three names on 88%.
>   With the card 4% off-centre in that crop: the number 93–98%, the first name 91–94%, all three names 84–87%.
>   These are photos, not live camera frames; treat every value as a suggestion the user confirms.

## What it does
- Reads the front (name and national number) and the back (national number again).
- **Checks the national number:**
  - exactly 14 digits;
  - a real birth date that is not in the future;
  - a known governorate code;
  - the front and back numbers agree.

  A number that fails a check comes back as **unread**, never as a guess.
- **Derives** birth date, sex and governorate from the national number.
- **Keeps compound names together:** «عبد الله», «أبو بكر» and «نور الدين» each count as one name.
- **Needs no Google Play Services**, so it should work on Huawei phones without them. Not yet tested on one.

## Usage

```dart
import 'package:id_document_ocr/id_document_ocr.dart';

final reader = await EgyptianIdReader.create(); // loads the bundled models once

// cardRegion = the card's rectangle in the photo, as fractions (0..1)
// of the decoded image. Pass it from your capture UI (e.g. a guide frame).
final front = await reader.readFront(frontJpegBytes, cardRegion: frontRect);
final back = await reader.readBack(backJpegBytes, cardRegion: backRect);

final result = EgyptianIdResult.merge(front, back);
if (result.nationalId.isRead) {
  final id = result.nationalId.value!;
  print(id.digits);      // 14 Western digits
  print(id.birthDate);   // from the number
  print(id.sex);         // NationalIdSex.male / .female
}
print(result.firstName.value);  // null when unread
print(result.nationalIdMatchesBack); // true, false or null (one side only)

await reader.dispose();
```

Already running a `PaddleOcrEngine` yourself, for example to find text in camera frames? Build the
reader on it so the models load once:

```dart
final engine = await PaddleOcrEngine.create();
final reader = EgyptianIdReader.withEngine(engine);
// ... engine.detect(frame) for the camera, reader.readFront(...) for the photo ...
await reader.dispose(); // leaves the engine open
await engine.dispose();
```

Each field is a `FieldResult`:
- `status` is `read` or `unread`.
- `value` holds the field when it was read.
- `confidence` runs from 0 to 1.
- For the national number, `votes`/`reads` say how many reads agreed.

Show unread fields as empty, and ask the user to type them.

### Threading
- **Model calls** go through a platform channel, so the reader must be used from the root isolate.
- **Image processing** (decoding aside) runs in short-lived background isolates.
- **Decoding** runs on the CPU in the plugin on Android, never on the GPU. Flutter's Impeller renderer on OpenGL ES
  (the fallback on Exynos, older MediaTek, Huawei and some Mali phones) can abort the app when a decoded `ui.Image` is
  resized or read back on the GPU (flutter#195319). `decodeRgba` is public, so an app can decode its own camera photos
  the same way. On iOS it decodes with `dart:ui`.

### Capture tips
- Crop to the card. `cardRegion` should hug the card's edges.
- Have the user hold the card flat, in even light, filling most of the frame.
- Reading time on real phones is still being measured. On an Android emulator on a laptop, a synthetic card took
  about 1 s for the front and 0.3 s for the back.

## Platform setup
**Android:** minSdk 24. Release builds keep ONNX Runtime's classes through the package's own ProGuard rules; nothing to add.

**iOS:** 15.1 or later. Raise your app's minimum if it is lower:
- Swift Package Manager (Flutter's default): set **Minimum Deployments** of the Runner target to 15.1.
- CocoaPods: also set `platform :ios, '15.1'` in `ios/Podfile`.

The first iOS build downloads ONNX Runtime's iOS framework (33 MB) from this repository's
[`ort-ios-1.28.0` release](https://github.com/A7MeDG0L0L/id_document_ocr/releases/tag/ort-ios-1.28.0) and checks its
SHA-256. Swift Package Manager caches it like any binary package. CocoaPods caches it in
`~/Library/Caches/id_document_ocr`; for an offline or mirrored build, set `ID_DOCUMENT_OCR_ORT_ZIP` to a local copy
(or another URL) of the same file before `pod install`. The framework is unpacked into the package's folder in the
pub cache; after cleaning the pub cache, run `pod install` again (or `flutter clean`).

## Models

The package bundles about 13 MB of models:

| Model | Source | Size |
|---|---|---|
| PP-OCRv5 mobile text detector | PaddleOCR, Apache-2.0 | 4.8 MB |
| PP-OCRv5 Arabic mobile recognizer | PaddleOCR, Apache-2.0 | 8.0 MB |

Sources and checksums are in [MODELS.md](MODELS.md). Pass your own models with `OcrModels(...)`, using an asset,
a file or bytes.

## Measuring accuracy: the example app

`example/` is an **OCR Lab**. Install it on a real phone and test real cards (with the owners' consent):
1. Photograph the front and the back.
2. Drag the box onto the card's edges.
3. Mark each value as right or wrong.

It compares the bundled recognizer (PaddleOCR's own Arabic model) with the EGY-OCR fine-tune of it, using a tight
crop and a looser crop. It keeps **only totals**: photos and read values are discarded after each card.

## Known limits
- **Names when the first-name line is missed.** The first name is read from above the father's line when the
  detector misses it. If the father's line itself is then read as the first line, the first name is left unread. But
  when the line after it is an address of two or more plain words, the second and third names can come from the
  address. Measured fixes for this made other cards worse, so it is left as is. Treat names as suggestions to confirm.
- **Fronts only were measured** with labels. The back is read for its number only.
- **Blurry photos.** Small print (the first name, the number on the front) needs a sharp photo. Through the Android
  emulator's virtual camera, the front's number does not read.

## Roadmap
- Passport reader (ICAO 9303 machine-readable zone).
- Card detection, so `cardRegion` becomes optional.

## License

Apache-2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for the bundled third-party models.
