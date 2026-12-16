## 0.1.0-dev.10

* Faster reads: fewer model runs per side.
  * The front's anchor search reads the upper rows top down only until it finds the title's
    second line, and the lower rows bottom up only until a row holds 14 digits or more. When
    both anchors are found, the names and the address are no longer recognized there.
  * The back recognizes only rows in its upper part, where the title and the number print.
  * The number stops reading its variants (stretched, CLAHE, both) once a valid number has
    `minNationalIdVotes` votes. `FieldResult.reads`, `votes` and `confidence` reflect what was
    read.
  * Differences from 0.1.0-dev.9, only with something besides the card in the crop: a
    14-digit row below the card's own number now wins over it; and when two different valid
    numbers each get two votes, the first to reach two wins (it was the higher confidence).
  * On the 93 labelled card fronts, at all 7 crop positions, every count is unchanged; reads
    were about 20% faster on an Android emulator. Backs have no labelled set.

## 0.1.0-dev.9

* New `EgyptianIdReader.withEngine(engine)`: a reader on a `PaddleOcrEngine` you already loaded,
  so an app that also runs the engine on camera frames loads the models once instead of twice
  (about 13 MB of models and two ONNX Runtime sessions less). Its `dispose` leaves the engine
  open for its owner. `EgyptianIdReader.create` is unchanged and still owns its engine.

## 0.1.0-dev.8

* Android: photos are decoded on the CPU in the plugin, never on the GPU. On phones where Flutter's
  Impeller renderer runs on OpenGL ES (Flutter 3.47 keeps Exynos 7870-9825, older MediaTek and
  Huawei phones off Vulkan), resizing or reading back a decoded `ui.Image` could abort the app
  with `blit_pass_gles.cc(88) ... Must be able to encode GL commands without error`
  (flutter#195319). Seen on a Galaxy Note 9 (Exynos 9810, Mali-G72) while scanning. A loop of
  `dart:ui` decodes crashed in 2 of 3 runs there; the CPU decode ran without one.
* New `decodeRgba(bytes, {targetWidth})`: the decode the reader uses, upright (EXIF orientation
  applied, as Flutter shows it) and sized as `ui.instantiateImageCodec` sizes it. Against
  `dart:ui` on an Android emulator, on all eight EXIF orientations, it matched pixel for pixel
  at full size and within 1.6/255 on average when scaled. On a Galaxy Note 9 the full-size
  difference was under 1/255 on average.
* `decodeCard` reads the photo's width from its header and decodes with `decodeRgba`.
* Names when the card fills less of the crop: when the anchors miss the subtitle but the
  name box reads it, the card is placed from it and the number row, and the box read there
  is kept if it holds more confident name lines. Header lines read with OCR slips
  («بصاقة خقيق الشخصب», «جمورية صة الحربيَة») are header, never names. On the 93 labelled
  fronts with the card 20% smaller in the crop: all three names 73.3% → 79.1%, first name
  77.9% → 83.7%; 10% smaller: 70.9% → 73.3%; a card that fills the crop is unchanged
  (90.7%), and so is the number everywhere.
* On Android a native plugin without `decodeRgba` (an app built before this version) is a
  `StateError`, never a silent fall back to the GPU path. Decodes larger than an eighth of
  the app's heap are refused with a `PlatformException`; pass a smaller `targetWidth`.

## 0.1.0-dev.7

* The father's line read as the first line is moved back to line 2 (and the
  first name looked for above it) only when the line after it is not a
  line of names (fewer than two names, or a lone letter): the address or
  marks. Seen on cards through the Android emulator's camera, where the
  second name came out as a single letter. On the 93 labeled fronts it
  fired twice and changed no count; on the 300 unlabeled fronts it never
  fired.

## 0.1.0-dev.6

* Replaces dev.5's father's-line guard, which on the labeled set made the
  second and third names worse on the cards it fired on (and would have
  broken a two-word given name such as «نور الهدى»). Now a first name of
  three names or more is left unread instead of filled in; nothing else
  moves.
* Measured on the final code. On 93 labeled fronts over six crops: wrong
  first names 23 (before dev.4) → 16, with second and third names unchanged.
  On 300 unlabeled fronts against 0.1.0-dev.3: 24 more first names read, 2
  three-name first names left unread, and no other field changed (numbers
  290 = 290).

## 0.1.0-dev.5

* A first name-line of several names is taken as the father's line (the
  first name's own line was missed, and the line after it is the address):
  the first name is then read from above it, or left unread, instead of
  filling the father's names in as the first name. Seen on a card through
  the Android emulator's camera.

## 0.1.0-dev.4

* First name: when the detector misses the short first-name line, it is now
  read from a band sized from the line below and placed on the card (it used
  to give up whenever that band reached above the name box, which was almost
  always). The band is narrowed to the word before it is read: to the
  right-aligned word the detector finds in it, else to the recognizer's
  right-most run of letters, so the patterned background beside the name no
  longer reads as extra letters. It is left unread when the band would reach
  past the card's edge, or the read is not a single name, has a stray lone
  letter, is a bare «عبد»/«الدين», repeats the line below or is the title.
* On 93 labeled real card fronts, read with a 5% crop margin: first name
  80% → 94%, all three names 77% → 88%, the number unchanged at 95% and never
  wrong. Over six crops (aligned, 5% margin, and 4% off-centre each way),
  wrong first names went from 23 to 17 in all. On 300 more card photos (no
  labels), 23 more first names read and no field that was read before
  changed.
* `RecognizedLine.textRect`: the detected text before padding.
* Internal: the CTC decoder records where on the line each letter was read.

## 0.1.0-dev.3

* Bundled recognizer: PaddleOCR's own PP-OCRv5 Arabic mobile model, replacing
  EGY-OCR's fine-tune of it. On 93 labeled real card fronts it was better on
  every field and about twice as fast.
* Finds the card in the crop from two printed anchors (the title's second line
  and the 14-digit row) and moves the field boxes with it, so a card held
  off-centre or small in the guide frame still reads
  (`EgyptianIdReader.create(findFieldsByContent: true)`, the default).
* National ID number:
  * read from the row the anchors found, then the layout box, then the box
    moved with the card;
  * accepted only when at least two reads agree (`minNationalIdVotes`). On the
    labeled set no wrong number was ever returned.
* Names:
  * «عبد» compounds are spelled joined, as the card prints them
    («عبدالحميد»), and «الله»/«الدين» join after a non-connecting letter;
  * a lone line of several names is taken as the second line (first name
    unread) instead of shifting the father's name into the first name;
  * a first-name line the detector missed is read from the band above line 2.
* `EgyptianIdBack.titleFound`: the front was photographed instead of the back.
* The name and number boxes reach the card's right edge.

* Faster front read: the title found while locating the card is reused
  (about 40% less time on the front).
* Fixes from a full review:
  * text rows are grouped the same whatever order the detector returns them;
  * a lone letter split off a word after a non-connecting letter is joined
    back («محمو د» → «محمود»);
  * an unread number's `raw` holds the longest digit run seen;
  * photos are decoded straight to the layout's card size;
  * iOS: the podspec's download is locked against parallel installs and
    explains an unwritable pub cache; the privacy manifest declares ONNX
    Runtime's file-timestamp API use;
  * requires Flutter 3.41 (the FlutterFramework package Swift Package Manager
    builds use);
  * the published example app builds without the comparison model.

Measured with the eval harness (`example/integration_test/eval_assets_test.dart`)
at a 5% crop margin: number 95.4% right and 0 wrong; all three names 76.7%; first
name 80.2%.

## 0.1.0-dev.2

* iOS support (iOS 15.1 and later), on ONNX Runtime 1.28.0 like Android.
  * Builds with Swift Package Manager (Flutter's default) or CocoaPods.
  * ONNX Runtime's iOS framework (33 MB) is downloaded at build time from this
    repository's `ort-ios-1.28.0` release and checked by SHA-256. Offline
    CocoaPods builds can set `ID_DOCUMENT_OCR_ORT_ZIP` to a local copy.
* The national ID number must pass its check digit (`EgyptianNationalId.tryParse`
  takes `requireCheckDigit`, default `true`).

## 0.1.0-dev.1

* First development build, not for production yet.
* Android only.
* On-device reader for the Egyptian national ID card. It reads:
  * the Arabic name;
  * the 14-digit national number, checked for a valid date, governorate code and front/back match.
* Models bundled: PaddleOCR PP-OCRv5 detector, plus EGY-OCR's fine-tuned Arabic recognizer.
* ONNX Runtime 1.28.0 on Android, with no Google Play Services dependency.
