import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:id_document_ocr/src/engine/image_ops.dart';

import 'egyptian_national_id_test.dart' show synthetic;

EgyptianIdFront front(FieldResult<EgyptianNationalId> id) => EgyptianIdFront(
      nationalId: id,
      firstName: const FieldResult.read('يوسف'),
      secondName: const FieldResult.unread(),
      thirdName: const FieldResult.unread(),
      nameLines: const [],
      titleFound: true,
      elapsed: Duration.zero,
    );

EgyptianIdBack back(FieldResult<EgyptianNationalId> id) =>
    EgyptianIdBack(nationalId: id, elapsed: Duration.zero);

FieldResult<EgyptianNationalId> read(String digits) =>
    FieldResult.read(EgyptianNationalId.tryParse(digits)!, confidence: 0.8);

void main() {
  final a = synthetic();
  final b = synthetic(sequence: '987');

  group('EgyptianIdResult.merge', () {
    test('both sides agree', () {
      final r = EgyptianIdResult.merge(front(read(a)), back(read(a)));
      expect(r.nationalId.value?.digits, a);
      expect(r.nationalIdMatchesBack, isTrue);
      expect(r.firstName.value, 'يوسف');
    });

    test('sides disagree: unread, never a guess', () {
      final r = EgyptianIdResult.merge(front(read(a)), back(read(b)));
      expect(r.nationalId.isRead, isFalse);
      expect(r.nationalIdMatchesBack, isFalse);
    });

    test('only one side read: that side, not confirmed', () {
      final r1 = EgyptianIdResult.merge(
          front(read(a)), back(const FieldResult.unread()));
      expect(r1.nationalId.value?.digits, a);
      expect(r1.nationalIdMatchesBack, isNull);
      final r2 = EgyptianIdResult.merge(
          front(const FieldResult.unread()), back(read(b)));
      expect(r2.nationalId.value?.digits, b);
    });

    test('one side only with a failing check digit: unread unless allowed', () {
      final good = synthetic();
      final badCheck = (int.parse(good[13]) + 1) % 10;
      final bad = synthetic(check: badCheck);
      final r = EgyptianIdResult.merge(
          front(const FieldResult.unread()), back(read(bad)));
      expect(r.nationalId.isRead, isFalse);
      expect(r.nationalId.raw, bad);
      final lenient = EgyptianIdResult.merge(
          front(const FieldResult.unread()), back(read(bad)), false);
      expect(lenient.nationalId.value?.digits, bad);
    });

    test('both sides agreeing do not need the check digit', () {
      final bad = synthetic(check: (int.parse(synthetic()[13]) + 1) % 10);
      final r = EgyptianIdResult.merge(front(read(bad)), back(read(bad)));
      expect(r.nationalId.value?.digits, bad);
      expect(r.nationalIdMatchesBack, isTrue);
    });

    test('neither side read', () {
      final r = EgyptianIdResult.merge(front(const FieldResult.unread()));
      expect(r.nationalId.isRead, isFalse);
      expect(r.back, isNull);
    });
  });

  group('image ops', () {
    RgbaImage solid(int w, int h, int r, int g, int bl) {
      final px = Uint8List(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        px
          ..[i * 4] = r
          ..[i * 4 + 1] = g
          ..[i * 4 + 2] = bl
          ..[i * 4 + 3] = 255;
      }
      return RgbaImage(w, h, px);
    }

    test('crop clamps to the image', () {
      final c = crop(solid(10, 10, 0, 0, 0), const PixelRect(8, 8, 5, 5));
      expect([c.width, c.height], [2, 2]);
    });

    test('detector input: long side 960, multiples of 32, BGR ImageNet norm',
        () {
      final input = toDetInput(solid(400, 100, 255, 0, 0));
      expect(input.width, 960);
      expect(input.height % 32, 0);
      final plane = input.width * input.height;
      // Pure red: B = 0, G = 0, R = 1.
      expect(input.data[0], closeTo((0 - 0.485) / 0.229, 1e-5));
      expect(input.data[2 * plane], closeTo((1 - 0.406) / 0.225, 1e-5));
    });

    test('recognizer input: height 48, at least 320 wide, zero padding', () {
      final (data, width) = toRecInput(solid(20, 10, 255, 255, 255));
      expect(width, 320);
      expect(data.length, 3 * 48 * 320);
      expect(data[0], closeTo(1.0, 1e-6)); // white pixel, normalized
      expect(data[48 * 320 - 1], 0); // padding on the right
    });

    test('stretch keeps height, CLAHE keeps size', () {
      final img = solid(20, 10, 120, 130, 140);
      final s = stretchHorizontal(img, 1.5);
      expect([s.width, s.height], [30, 10]);
      final c = clahe(img);
      expect([c.width, c.height], [20, 10]);
    });
  });
}
