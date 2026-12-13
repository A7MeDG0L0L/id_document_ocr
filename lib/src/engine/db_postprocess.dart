import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'image_ops.dart';

/// A text box found by the detector, in source-image pixels.
@immutable
class TextBox {
  /// Creates a box.
  const TextBox(this.rect, this.score);

  /// Axis-aligned bounds in the source image.
  final PixelRect rect;

  /// Mean detector probability inside the box, from 0 to 1.
  final double score;

  @override
  String toString() => 'TextBox($rect, ${score.toStringAsFixed(2)})';
}

/// Turns a DB probability map into text boxes, following PaddleOCR's
/// `DBPostProcess`: threshold the map at [thresh], keep connected regions whose
/// mean probability reaches [boxThresh], and grow each region by
/// `area * unclipRatio / perimeter` on every side.
///
/// Boxes are axis-aligned, which suits a card that has already been cropped
/// and straightened. [scaleX] and [scaleY] map tensor pixels back to the
/// source image (tensor size divided by source size).
List<TextBox> dbPostprocess(
  Float32List prob,
  int width,
  int height, {
  double thresh = 0.3,
  double boxThresh = 0.6,
  double unclipRatio = 1.5,
  int minSize = 3,
  int maxCandidates = 1000,
  double scaleX = 1,
  double scaleY = 1,
}) {
  assert(prob.length == width * height, 'probability map size');
  final visited = Uint8List(width * height);
  final boxes = <TextBox>[];
  final queue = Int32List(width * height);

  for (var start = 0; start < width * height; start++) {
    if (visited[start] == 1 || prob[start] <= thresh) continue;
    // Flood-fill one 8-connected region.
    var head = 0;
    var tail = 0;
    queue[tail++] = start;
    visited[start] = 1;
    var minX = width, minY = height, maxX = -1, maxY = -1;
    var sum = 0.0;
    while (head < tail) {
      final i = queue[head++];
      final x = i % width;
      final y = i ~/ width;
      sum += prob[i];
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      for (var dy = -1; dy <= 1; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= height) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final nx = x + dx;
          if ((dx == 0 && dy == 0) || nx < 0 || nx >= width) continue;
          final n = ny * width + nx;
          if (visited[n] == 0 && prob[n] > thresh) {
            visited[n] = 1;
            queue[tail++] = n;
          }
        }
      }
    }

    final w = maxX - minX + 1;
    final h = maxY - minY + 1;
    if (math.min(w, h) < minSize) continue;
    final score = sum / tail;
    if (score < boxThresh) continue;

    final distance = w * h * unclipRatio / (2 * (w + h));
    // Size check in probability-map pixels, as PaddleOCR does, before scaling.
    if (math.min(w, h) + 2 * distance < minSize + 2) continue;
    final x0 = (minX - distance) / scaleX;
    final y0 = (minY - distance) / scaleY;
    final x1 = (maxX + 1 + distance) / scaleX;
    final y1 = (maxY + 1 + distance) / scaleY;
    boxes.add(TextBox(
      PixelRect(
        x0.floor(),
        y0.floor(),
        (x1 - x0).ceil(),
        (y1 - y0).ceil(),
      ),
      score,
    ));
    if (boxes.length >= maxCandidates) break;
  }

  boxes.sort((a, b) {
    final dy = a.rect.top.compareTo(b.rect.top);
    return dy != 0 ? dy : b.rect.left.compareTo(a.rect.left);
  });
  return boxes;
}

/// Groups [boxes] into text lines, top to bottom. Two boxes share a line when
/// their vertical overlap is at least half the shorter box's height and, with
/// [maxGap], the horizontal gap between them is at most [maxGap] times the
/// taller one's height (so text in separate columns stays separate). Each line
/// is the union of its boxes.
List<PixelRect> groupIntoLines(List<TextBox> boxes, {double? maxGap}) {
  bool sameLine(PixelRect a, PixelRect b) {
    final overlap = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    final gap = math.max(a.left, b.left) - math.min(a.right, b.right);
    return overlap >= 0.5 * math.min(a.height, b.height) &&
        (maxGap == null || gap <= maxGap * math.max(a.height, b.height));
  }

  PixelRect union(PixelRect a, PixelRect b) {
    final left = math.min(a.left, b.left);
    final top = math.min(a.top, b.top);
    return PixelRect(
      left,
      top,
      math.max(a.right, b.right) - left,
      math.max(a.bottom, b.bottom) - top,
    );
  }

  final lines = [for (final b in boxes) b.rect];
  // Merge until nothing changes, so the result doesn't depend on the order
  // the boxes came in (a middle box arriving last still bridges a row).
  var merged = true;
  while (merged) {
    merged = false;
    for (var i = 0; i < lines.length && !merged; i++) {
      for (var j = i + 1; j < lines.length; j++) {
        if (sameLine(lines[i], lines[j])) {
          lines[i] = union(lines[i], lines.removeAt(j));
          merged = true;
          break;
        }
      }
    }
  }
  lines.sort((a, b) => a.top.compareTo(b.top));
  return lines;
}
