## 0.1.0-dev.1

* First development build, not for production yet.
* Android only.
* On-device reader for the Egyptian national ID card. It reads:
  * the Arabic name;
  * the 14-digit national number, checked for a valid date, governorate code and front/back match.
* Models bundled: PaddleOCR PP-OCRv5 detector, plus EGY-OCR's fine-tuned Arabic recognizer.
* ONNX Runtime 1.28.0 on Android, with no Google Play Services dependency.
