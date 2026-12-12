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
