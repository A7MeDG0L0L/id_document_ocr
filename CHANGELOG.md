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
