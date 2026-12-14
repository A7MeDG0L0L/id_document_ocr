import 'dart:io' show Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../engine/image_ops.dart';

const MethodChannel _channel = MethodChannel(
  'io.github.a7medg0l0l/id_document_ocr',
);

/// Whether [decodeRgba] decodes in the plugin instead of with `dart:ui`.
/// Null means on Android only. For tests.
@visibleForTesting
bool? debugDecodeInPlugin;

/// Decodes [bytes] (an encoded image, such as a camera JPEG) to RGBA,
/// upright: with its EXIF orientation applied, as Flutter shows it.
///
/// With [targetWidth] the image is scaled to that width, and its height
/// follows as `ui.instantiateImageCodec` computes it
/// (`targetWidth ~/ (width / height)`).
///
/// On Android this runs on the CPU, in the plugin, and never uses the GPU.
/// Flutter's Impeller renderer on OpenGL ES, the fallback on Exynos, older
/// MediaTek, Huawei and some Mali phones, can abort the app when a decoded
/// `ui.Image` is resized or read back on the GPU (flutter#195319); it is
/// intermittent and needs no camera. Elsewhere it decodes with `dart:ui`.
///
/// Throws when [bytes] are not an image the platform can decode: a
/// [PlatformException] from the plugin, or the `dart:ui` decoder's exception.
/// On Android it throws a [StateError] rather than use the GPU when the
/// app's native plugin predates this method. Must be called from the root
/// isolate, or one with a `BackgroundIsolateBinaryMessenger`.
Future<RgbaImage> decodeRgba(Uint8List bytes, {int? targetWidth}) async {
  if (debugDecodeInPlugin ?? Platform.isAndroid) {
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>(
        'decodeRgba',
        <String, Object?>{'bytes': bytes, 'targetWidth': targetWidth},
      );
      return RgbaImage(
        reply!['width']! as int,
        reply['height']! as int,
        reply['pixels']! as Uint8List,
      );
    } on MissingPluginException {
      // Never fall back to dart:ui here: on Android that is the GPU path this
      // decode exists to avoid. The app was built with an older plugin, for
      // example a Dart-only patch over a build from before 0.1.0-dev.8.
      throw StateError(
        'id_document_ocr: the native plugin has no decodeRgba. Rebuild the '
        'app with id_document_ocr 0.1.0-dev.8 or later.',
      );
    }
  }
  return _decodeWithDartUi(bytes, targetWidth);
}

Future<RgbaImage> _decodeWithDartUi(Uint8List bytes, int? targetWidth) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: targetWidth);
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw StateError('Could not read the decoded image back.');
      }
      return RgbaImage(
        image.width,
        image.height,
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
