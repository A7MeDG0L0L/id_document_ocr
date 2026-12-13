import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// An 8-bit RGBA image in row-major order.
class RgbaImage {
  /// Wraps [pixels], which must hold `width * height * 4` bytes.
  RgbaImage(this.width, this.height, this.pixels)
      : assert(width > 0 && height > 0, 'empty image'),
        assert(pixels.length == width * height * 4, 'pixel buffer size');

  /// Width in pixels.
  final int width;

  /// Height in pixels.
  final int height;

  /// RGBA bytes, row-major.
  final Uint8List pixels;
}

/// An integer rectangle inside an image.
@immutable
class PixelRect {
  /// Creates a rectangle.
  const PixelRect(this.left, this.top, this.width, this.height);

  /// The left edge.
  final int left;

  /// The top edge.
  final int top;

  /// The width.
  final int width;

  /// The height.
  final int height;

  /// The right edge, exclusive.
  int get right => left + width;

  /// The bottom edge, exclusive.
  int get bottom => top + height;

  /// Vertical centre.
  double get centerY => top + height / 2;

  /// This rectangle limited to an image of [imageWidth] by [imageHeight].
  PixelRect clampTo(int imageWidth, int imageHeight) {
    final l = left.clamp(0, imageWidth - 1);
    final t = top.clamp(0, imageHeight - 1);
    final r = right.clamp(l + 1, imageWidth);
    final b = bottom.clamp(t + 1, imageHeight);
    return PixelRect(l, t, r - l, b - t);
  }

  @override
  String toString() => 'PixelRect($left, $top, $width x $height)';
}

/// A detector input tensor and how it maps back to the source image.
@immutable
class DetInput {
  /// Creates a detector input.
  const DetInput(this.data, this.width, this.height, this.scaleX, this.scaleY);

  /// `[1, 3, height, width]`, BGR, ImageNet-normalized.
  final Float32List data;

  /// Tensor width, a multiple of 32.
  final int width;

  /// Tensor height, a multiple of 32.
  final int height;

  /// Tensor width divided by source width.
  final double scaleX;

  /// Tensor height divided by source height.
  final double scaleY;
}

/// Copies the pixels inside [rect], after clamping it to [src].
RgbaImage crop(RgbaImage src, PixelRect rect) {
  final r = rect.clampTo(src.width, src.height);
  final out = Uint8List(r.width * r.height * 4);
  for (var y = 0; y < r.height; y++) {
    final from = ((r.top + y) * src.width + r.left) * 4;
    out.setRange(y * r.width * 4, (y + 1) * r.width * 4, src.pixels, from);
  }
  return RgbaImage(r.width, r.height, out);
}

/// Resizes [src] to [width] by [height] with bilinear sampling.
RgbaImage resizeBilinear(RgbaImage src, int width, int height) {
  if (width == src.width && height == src.height) return src;
  final out = Uint8List(width * height * 4);
  final sx = src.width / width;
  final sy = src.height / height;
  final p = src.pixels;
  for (var y = 0; y < height; y++) {
    final fy = math.max(0.0, (y + 0.5) * sy - 0.5);
    final y0 = math.min(fy.floor(), src.height - 1);
    final y1 = math.min(y0 + 1, src.height - 1);
    final wy = fy - y0;
    for (var x = 0; x < width; x++) {
      final fx = math.max(0.0, (x + 0.5) * sx - 0.5);
      final x0 = math.min(fx.floor(), src.width - 1);
      final x1 = math.min(x0 + 1, src.width - 1);
      final wx = fx - x0;
      final i00 = (y0 * src.width + x0) * 4;
      final i01 = (y0 * src.width + x1) * 4;
      final i10 = (y1 * src.width + x0) * 4;
      final i11 = (y1 * src.width + x1) * 4;
      final o = (y * width + x) * 4;
      for (var c = 0; c < 4; c++) {
        final top = p[i00 + c] + (p[i01 + c] - p[i00 + c]) * wx;
        final bottom = p[i10 + c] + (p[i11 + c] - p[i10 + c]) * wx;
        out[o + c] = (top + (bottom - top) * wy).round().clamp(0, 255);
      }
    }
  }
  return RgbaImage(width, height, out);
}

/// Stretches [src] sideways by [factor], keeping its height. Wider digits help
/// CTC recognizers that merge repeated characters.
RgbaImage stretchHorizontal(RgbaImage src, double factor) => resizeBilinear(
      src,
      math.max(1, (src.width * factor).round()),
      src.height,
    );

/// Detector input as PaddleOCR's `DetResizeForTest(resize_long)` builds it:
/// the long side is scaled to [longSide], each side is rounded to a multiple
/// of 32 (at least 32), then BGR channels are normalized with ImageNet
/// mean and std.
DetInput toDetInput(RgbaImage src, {int longSide = 960}) {
  final ratio = longSide / math.max(src.width, src.height);
  int to32(double v) => math.max(32, (v / 32).round() * 32);
  final w = to32(src.width * ratio);
  final h = to32(src.height * ratio);
  final img = resizeBilinear(src, w, h);
  const mean = [0.485, 0.456, 0.406]; // applied to B, G, R
  const std = [0.229, 0.224, 0.225];
  final plane = w * h;
  final out = Float32List(3 * plane);
  final p = img.pixels;
  for (var i = 0; i < plane; i++) {
    final r = p[i * 4] / 255.0;
    final g = p[i * 4 + 1] / 255.0;
    final b = p[i * 4 + 2] / 255.0;
    out[i] = (b - mean[0]) / std[0];
    out[plane + i] = (g - mean[1]) / std[1];
    out[2 * plane + i] = (r - mean[2]) / std[2];
  }
  return DetInput(out, w, h, w / src.width, h / src.height);
}

/// Recognizer input for one text line, as PaddleOCR builds it: scaled to
/// [height] keeping the aspect ratio, BGR normalized as `(v / 255 - 0.5) / 0.5`,
/// and zero-padded on the right to at least [minWidth].
///
/// Returns the tensor data (`[1, 3, height, width]`), its width, and the
/// width the line itself fills (the rest is padding).
(Float32List, int, int) toRecInput(
  RgbaImage line, {
  int height = 48,
  int minWidth = 320,
  int maxWidth = 1600,
}) {
  final scaledWidth = math
      .max(1, (height * line.width / line.height).ceil())
      .clamp(1, maxWidth);
  final width = math.max(minWidth, scaledWidth);
  final img = resizeBilinear(line, scaledWidth, height);
  final plane = width * height;
  final out = Float32List(3 * plane); // zeros pad the right side
  final p = img.pixels;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < scaledWidth; x++) {
      final s = (y * scaledWidth + x) * 4;
      final d = y * width + x;
      out[d] = p[s + 2] / 127.5 - 1.0; // B
      out[plane + d] = p[s + 1] / 127.5 - 1.0; // G
      out[2 * plane + d] = p[s] / 127.5 - 1.0; // R
    }
  }
  return (out, width, scaledWidth);
}

/// Grey-level contrast-limited adaptive histogram equalization (CLAHE).
///
/// Returns a grey image (R = G = B). It lifts dark ink off the patterned
/// security background of ID cards before a second recognition pass.
RgbaImage clahe(RgbaImage src, {int tiles = 8, double clipLimit = 2.0}) {
  final w = src.width;
  final h = src.height;
  final grey = Uint8List(w * h);
  for (var i = 0; i < w * h; i++) {
    final p = i * 4;
    grey[i] = (0.299 * src.pixels[p] +
            0.587 * src.pixels[p + 1] +
            0.114 * src.pixels[p + 2])
        .round()
        .clamp(0, 255);
  }
  final tx = math.min(tiles, w);
  final ty = math.min(tiles, h);
  final tileW = w / tx;
  final tileH = h / ty;
  // One lookup table per tile.
  final luts = List<Uint8List>.generate(tx * ty, (t) {
    final x0 = ((t % tx) * tileW).floor();
    final y0 = ((t ~/ tx) * tileH).floor();
    final x1 = (((t % tx) + 1) * tileW).floor().clamp(x0 + 1, w);
    final y1 = (((t ~/ tx) + 1) * tileH).floor().clamp(y0 + 1, h);
    final hist = Int32List(256);
    for (var y = y0; y < y1; y++) {
      for (var x = x0; x < x1; x++) {
        hist[grey[y * w + x]]++;
      }
    }
    final count = (x1 - x0) * (y1 - y0);
    final limit = math.max(1, (clipLimit * count / 256).round());
    var excess = 0;
    for (var i = 0; i < 256; i++) {
      if (hist[i] > limit) {
        excess += hist[i] - limit;
        hist[i] = limit;
      }
    }
    final share = excess ~/ 256;
    final rest = excess % 256;
    for (var i = 0; i < 256; i++) {
      hist[i] += share + (i < rest ? 1 : 0);
    }
    final lut = Uint8List(256);
    var sum = 0;
    for (var i = 0; i < 256; i++) {
      sum += hist[i];
      lut[i] = (sum * 255 / count).round().clamp(0, 255);
    }
    return lut;
  });

  final out = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    final gy = (y + 0.5) / tileH - 0.5;
    final ty0 = gy.floor().clamp(0, ty - 1);
    final ty1 = (ty0 + 1).clamp(0, ty - 1);
    final wy = (gy - ty0).clamp(0.0, 1.0);
    for (var x = 0; x < w; x++) {
      final gx = (x + 0.5) / tileW - 0.5;
      final tx0 = gx.floor().clamp(0, tx - 1);
      final tx1 = (tx0 + 1).clamp(0, tx - 1);
      final wx = (gx - tx0).clamp(0.0, 1.0);
      final v = grey[y * w + x];
      final a = luts[ty0 * tx + tx0][v];
      final b = luts[ty0 * tx + tx1][v];
      final c = luts[ty1 * tx + tx0][v];
      final d = luts[ty1 * tx + tx1][v];
      final top = a + (b - a) * wx;
      final bottom = c + (d - c) * wx;
      final value = (top + (bottom - top) * wy).round().clamp(0, 255);
      final o = (y * w + x) * 4;
      out[o] = value;
      out[o + 1] = value;
      out[o + 2] = value;
      out[o + 3] = 255;
    }
  }
  return RgbaImage(w, h, out);
}
