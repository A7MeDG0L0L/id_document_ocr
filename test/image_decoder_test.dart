import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:id_document_ocr/src/native/image_decoder.dart'
    show debugDecodeInPlugin;

const _channel = MethodChannel('io.github.a7medg0l0l/id_document_ocr');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDecodeInPlugin = null;
    messenger.setMockMethodCallHandler(_channel, null);
  });

  group('decodeRgba in the plugin', () {
    setUp(() => debugDecodeInPlugin = true);

    test('sends the bytes and the width, and wraps the reply', () async {
      MethodCall? sent;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        sent = call;
        return <String, Object?>{
          'width': 2,
          'height': 1,
          'pixels': Uint8List.fromList([1, 2, 3, 255, 4, 5, 6, 255]),
        };
      });
      final bytes = Uint8List.fromList([0xFF, 0xD8, 0xFF]);

      final image = await decodeRgba(bytes, targetWidth: 2);

      expect(sent?.method, 'decodeRgba');
      final args = sent!.arguments as Map<Object?, Object?>;
      expect(args['bytes'], bytes);
      expect(args['targetWidth'], 2);
      expect(image.width, 2);
      expect(image.height, 1);
      expect(image.pixels, [1, 2, 3, 255, 4, 5, 6, 255]);
    });

    test('passes no width when none is asked for', () async {
      Object? width = 'unset';
      messenger.setMockMethodCallHandler(_channel, (call) async {
        width = (call.arguments as Map<Object?, Object?>)['targetWidth'];
        return <String, Object?>{
          'width': 1,
          'height': 1,
          'pixels': Uint8List(4),
        };
      });

      await decodeRgba(Uint8List.fromList([1]));

      expect(width, isNull);
    });

    test('a decode error from the plugin reaches the caller', () async {
      messenger.setMockMethodCallHandler(_channel, (call) async {
        throw PlatformException(code: 'io_error', message: 'Not an image.');
      });

      await expectLater(
        decodeRgba(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<PlatformException>()),
      );
    });

    test('without the plugin it falls back to dart:ui', () async {
      // No handler: MissingPluginException. dart:ui then rejects the bytes,
      // which shows the fallback ran.
      await expectLater(
        decodeRgba(Uint8List.fromList([1, 2, 3])),
        throwsA(isNot(isA<MissingPluginException>())),
      );
    });
  });
}
