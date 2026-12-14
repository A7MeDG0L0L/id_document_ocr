/// On-device OCR for identity documents, starting with the Egyptian
/// national ID card. Runs PaddleOCR models on ONNX Runtime; images never leave
/// the device.
///
/// Start with `EgyptianIdReader`.
library;

export 'src/documents/egyptian_id/arabic_name_parser.dart'
    show ParsedArabicName, parseEgyptianName, splitNameUnits;
export 'src/documents/egyptian_id/egyptian_id_reader.dart';
export 'src/documents/egyptian_id/egyptian_national_id.dart';
export 'src/documents/field_result.dart';
export 'src/engine/image_ops.dart' show PixelRect, RgbaImage;
export 'src/engine/paddle_ocr_engine.dart'
    show OcrModels, PaddleOcrEngine, RecognizedLine;
export 'src/native/image_decoder.dart' show decodeRgba;
export 'src/native/ort_bridge.dart' show OrtModelSource, OrtSession, OrtTensor;
