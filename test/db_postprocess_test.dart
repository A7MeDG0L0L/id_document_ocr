import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:id_document_ocr/src/engine/db_postprocess.dart';

Float32List map(int w, int h, List<(int, int, int, int, double)> blobs) {
  final out = Float32List(w * h);
  for (final (x, y, bw, bh, p) in blobs) {
    for (var j = y; j < y + bh; j++) {
      for (var i = x; i < x + bw; i++) {
        out[j * w + i] = p;
      }
    }
  }
  return out;
}

void main() {
  test('finds each region, scores it and unclips it', () {
    final prob = map(100, 40, [(10, 5, 30, 6, 0.9), (60, 25, 20, 6, 0.9)]);
    final boxes = dbPostprocess(prob, 100, 40);
    expect(boxes, hasLength(2));
    // 30x6 region: distance = 30*6*1.5 / (2*(30+6)) = 3.75.
    final first = boxes.first.rect;
    expect(first.left, 6);
    expect(first.top, 1);
    expect(first.width, 38);
    expect(boxes.first.score, closeTo(0.9, 1e-6));
  });

  test('drops faint regions and specks', () {
    final prob = map(50, 20, [(5, 5, 20, 5, 0.5), (40, 10, 2, 2, 0.95)]);
    expect(dbPostprocess(prob, 50, 20), isEmpty);
  });

  test('maps tensor pixels back to the source image', () {
    final prob = map(64, 32, [(16, 8, 16, 8, 0.9)]);
    final box =
        dbPostprocess(prob, 64, 32, unclipRatio: 0, scaleX: 2, scaleY: 2)
            .single
            .rect;
    expect(box.left, 8);
    expect(box.top, 4);
    expect(box.width, 8);
    expect(box.height, 4);
  });

  test('groupIntoLines merges boxes on the same row', () {
    const boxes = [
      TextBox(PixelRect(60, 10, 30, 10), 0.9),
      TextBox(PixelRect(10, 12, 40, 10), 0.9),
      TextBox(PixelRect(10, 40, 70, 10), 0.9),
    ];
    final lines = groupIntoLines(boxes);
    expect(lines, hasLength(2));
    expect(lines.first.left, 10);
    expect(lines.first.right, 90);
    expect(lines.last.top, 40);
  });
}
