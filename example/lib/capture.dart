import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:id_document_ocr/id_document_ocr.dart';
import 'package:image_picker/image_picker.dart';

/// A photo of one card side and where the card is in it.
class CapturedSide {
  /// Creates a captured side.
  const CapturedSide(this.bytes, this.region);

  /// The encoded photo, kept in memory only.
  final Uint8List bytes;

  /// The card's rectangle, as fractions of the photo.
  final Rect region;

  /// The same card, cropped the way a looser, hand-held guide frame would
  /// crop it: 6 % bigger on every side and shifted 2 % to the right.
  Rect get looseRegion {
    final dx = region.width * 0.06;
    final dy = region.height * 0.06;
    final shift = region.width * 0.02;
    return Rect.fromLTRB(
      (region.left - dx + shift).clamp(0.0, 1.0),
      (region.top - dy).clamp(0.0, 1.0),
      (region.right + dx + shift).clamp(0.0, 1.0),
      (region.bottom + dy).clamp(0.0, 1.0),
    );
  }
}

/// Takes or picks a photo, then asks the tester to fit the card box to it.
/// The picker's temporary copy is deleted as soon as it is read.
Future<CapturedSide?> captureCardSide(
    BuildContext context, String title) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            title: Text(title, style: Theme.of(context).textTheme.titleMedium)),
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('Take a photo'),
          onTap: () => Navigator.pop(context, ImageSource.camera),
        ),
        ListTile(
          leading: const Icon(Icons.photo_library_outlined),
          title: const Text('Choose from gallery'),
          onTap: () => Navigator.pop(context, ImageSource.gallery),
        ),
      ]),
    ),
  );
  if (source == null) return null;
  final file = await ImagePicker()
      .pickImage(source: source, maxWidth: 3000, imageQuality: 95);
  if (file == null) return null;
  final bytes = await file.readAsBytes();
  try {
    await File(file.path).delete();
  } catch (_) {
    // The picker may hand back a file we cannot delete; nothing else to do.
  }
  if (!context.mounted) return null;
  final region = await Navigator.of(context).push<Rect>(
    MaterialPageRoute(builder: (_) => CropPage(bytes: bytes, title: title)),
  );
  return region == null ? null : CapturedSide(bytes, region);
}

/// Shows the photo with a card-shaped box the tester drags and pinches onto
/// the card's edges.
class CropPage extends StatefulWidget {
  /// Creates the page.
  const CropPage({super.key, required this.bytes, required this.title});

  /// The encoded photo.
  final Uint8List bytes;

  /// What is being cropped.
  final String title;

  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> {
  Size? _image;
  Rect _rect = const Rect.fromLTWH(0.1, 0.3, 0.8, 0.4);
  Rect _start = Rect.zero;

  @override
  void initState() {
    super.initState();
    ui.instantiateImageCodec(widget.bytes).then((codec) async {
      final frame = await codec.getNextFrame();
      final size =
          Size(frame.image.width.toDouble(), frame.image.height.toDouble());
      frame.image.dispose();
      codec.dispose();
      if (!mounted) return;
      setState(() {
        _image = size;
        _rect = _fit(0.5, 0.5, 0.85);
      });
    });
  }

  /// A card-shaped box of [width] (fraction of photo width) centred on
  /// ([cx], [cy]), shrunk to fit the photo.
  Rect _fit(double cx, double cy, double width) {
    final image = _image!;
    const aspect = EgyptianIdLayout.cardAspectRatio;
    var w = width.clamp(0.15, 1.0);
    var h = w * image.width / (image.height * aspect);
    if (h > 1) {
      h = 1;
      w = h * image.height * aspect / image.width;
    }
    final left = (cx - w / 2).clamp(0.0, 1.0 - w);
    final top = (cy - h / 2).clamp(0.0, 1.0 - h);
    return Rect.fromLTWH(left, top, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: image == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                    'Drag and pinch the box until it matches the card\'s edges.'),
              ),
              Expanded(
                child: LayoutBuilder(builder: (context, constraints) {
                  final scale = math.min(
                    constraints.maxWidth / image.width,
                    constraints.maxHeight / image.height,
                  );
                  final shown = Size(image.width * scale, image.height * scale);
                  return Center(
                    child: SizedBox.fromSize(
                      size: shown,
                      child: GestureDetector(
                        onScaleStart: (_) => _start = _rect,
                        onScaleUpdate: (d) => setState(() {
                          final moved = _start.center.translate(
                            d.focalPointDelta.dx / shown.width,
                            d.focalPointDelta.dy / shown.height,
                          );
                          _start = Rect.fromCenter(
                              center: moved,
                              width: _start.width,
                              height: _start.height);
                          _rect =
                              _fit(moved.dx, moved.dy, _start.width * d.scale);
                        }),
                        onScaleEnd: (_) => _start = _rect,
                        child: Stack(fit: StackFit.expand, children: [
                          Image.memory(widget.bytes,
                              fit: BoxFit.fill, gaplessPlayback: true),
                          CustomPaint(painter: _BoxPainter(_rect)),
                        ]),
                      ),
                    ),
                  );
                }),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  const Text('Box size'),
                  Expanded(
                    child: Slider(
                      value: _rect.width,
                      min: 0.15,
                      max: 1.0,
                      onChanged: (w) => setState(() =>
                          _rect = _fit(_rect.center.dx, _rect.center.dy, w)),
                    ),
                  ),
                ]),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, _rect),
                      child: const Text('Use this crop'),
                    ),
                  ),
                ),
              ),
            ]),
    );
  }
}

class _BoxPainter extends CustomPainter {
  _BoxPainter(this.rect);
  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Rect.fromLTWH(
      rect.left * size.width,
      rect.top * size.height,
      rect.width * size.width,
      rect.height * size.height,
    );
    final scrim = Path()
      ..addRect(Offset.zero & size)
      ..addRect(box)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(scrim, Paint()..color = const Color(0x99000000));
    canvas.drawRect(
      box,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = const Color(0xFF7CFC00),
    );
  }

  @override
  bool shouldRepaint(_BoxPainter old) => old.rect != rect;
}
