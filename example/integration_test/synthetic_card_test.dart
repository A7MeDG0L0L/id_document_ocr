// Runs the real models on a synthetic card drawn with Flutter's text engine.
// No real card, name or number is used: the name is made up and the number is
// generated from its parts.
//
//   cd example && flutter test integration_test/synthetic_card_test.dart -d <device>
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:integration_test/integration_test.dart';

const int _w = 1280;
const int _h = 808;
const String _indic = '٠١٢٣٤٥٦٧٨٩';

String _syntheticId() {
  const body = '2900115012345';
  const weights = [2, 7, 6, 5, 4, 3, 2, 7, 6, 5, 4, 3, 2];
  var sum = 0;
  for (var i = 0; i < 13; i++) {
    sum += int.parse(body[i]) * weights[i];
  }
  return '$body${(11 - sum % 11) % 10}';
}

String _toIndic(String digits) =>
    digits.split('').map((d) => _indic[int.parse(d)]).join();

void _text(
  Canvas canvas,
  String text, {
  required double right,
  required double top,
  required double size,
  bool bold = true,
  TextDirection direction = TextDirection.rtl,
  double letterSpacing = 0,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        color: const Color(0xFF1A1A1A),
        fontSize: size,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        letterSpacing: letterSpacing,
      ),
    ),
    textDirection: direction,
  )..layout();
  painter.paint(canvas, Offset(right * _w - painter.width, top * _h));
}

Future<Uint8List> _render(void Function(Canvas) draw) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, _w * 1.0, _h * 1.0),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(_w * 1.0, _h * 1.0),
        const [Color(0xFFEDE8DA), Color(0xFFDCE6EA)],
      ),
  );
  draw(canvas);
  final image = await recorder.endRecording().toImage(_w, _h);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('reads a synthetic Egyptian ID end to end', (tester) async {
    final id = _syntheticId();
    final indic = _toIndic(id);

    late Uint8List front;
    late Uint8List back;
    late EgyptianIdResult result;
    await tester.runAsync(() async {
      front = await _render((c) {
        c.drawRect(const Rect.fromLTWH(40, 70, 300, 400),
            Paint()..color = const Color(0xFFB0B4BA));
        _text(c, 'جمهورية مصر العربية', right: 0.80, top: 0.04, size: 34);
        _text(c, 'بطاقة تحقيق الشخصية', right: 0.80, top: 0.12, size: 34);
        _text(c, 'يوسف', right: 0.95, top: 0.27, size: 54);
        _text(c, 'محمود عبد الحميد السيد', right: 0.95, top: 0.36, size: 54);
        _text(c, '١٢ شارع النصر',
            right: 0.95, top: 0.49, size: 42, bold: false);
        _text(c, 'مدينة نصر - القاهرة',
            right: 0.95, top: 0.57, size: 42, bold: false);
        _text(c, indic,
            right: 0.95,
            top: 0.76,
            size: 58,
            direction: TextDirection.ltr,
            letterSpacing: 4);
      });
      back = await _render((c) {
        _text(c, '٢٠٢٤/٠٥',
            right: 0.42, top: 0.05, size: 36, direction: TextDirection.ltr);
        _text(c, indic,
            right: 0.88,
            top: 0.05,
            size: 40,
            direction: TextDirection.ltr,
            letterSpacing: 3);
        _text(c, 'عامل', right: 0.80, top: 0.15, size: 36, bold: false);
      });

      // With --dart-define=DUMP_SYNTHETIC=true the images are printed as
      // base64, so they can be rebuilt on the host for a manual Lab run.
      if (const bool.fromEnvironment('DUMP_SYNTHETIC')) {
        for (final (name, bytes) in [('front', front), ('back', back)]) {
          final b64 = base64Encode(bytes);
          for (var i = 0; i < b64.length; i += 800) {
            // ignore: avoid_print
            print(
                'SYNTH:$name:${b64.substring(i, i + 800 > b64.length ? b64.length : i + 800)}');
          }
        }
      }

      final reader = await EgyptianIdReader.create();
      try {
        result = EgyptianIdResult.merge(
          await reader.readFront(front),
          await reader.readBack(back),
        );
      } finally {
        await reader.dispose();
      }
    });

    // Printed so a failing run shows what was read (synthetic values only).
    debugPrint('front lines: ${result.front.nameLines}');
    debugPrint(
        'names: ${result.firstName} | ${result.secondName} | ${result.thirdName}');
    debugPrint(
        'nid: ${result.nationalId} front=${result.front.nationalId} back=${result.back?.nationalId}');
    debugPrint('title found: ${result.front.titleFound} · '
        'front ${result.front.elapsed.inMilliseconds} ms · back ${result.back?.elapsed.inMilliseconds} ms');

    expect(result.nationalId.value?.digits, id);
    expect(result.nationalIdMatchesBack, isTrue);
    expect(result.firstName.value, 'يوسف');
    expect(result.secondName.value, 'محمود');
    expect(result.thirdName.value, 'عبدالحميد');
    expect(result.front.titleFound, isTrue);
  });
}
