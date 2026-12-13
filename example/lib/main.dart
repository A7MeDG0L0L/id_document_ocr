import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:id_document_ocr/id_document_ocr.dart';

import 'capture.dart';
import 'lab_store.dart';
import 'run_page.dart';

/// The recognizers the lab compares, by display name.
final Map<String, OcrModels> labModels = {
  'PaddleOCR (bundled)': OcrModels.bundled,
  'EGY-OCR fine-tune': OcrModels(
    detector: OcrModels.bundled.detector,
    recognizer: const OrtModelSource.asset(
      'assets/models/rec_arabic_egyocr_v1.onnx',
    ),
    dictionaryAsset: OcrModels.bundled.dictionaryAsset,
  ),
};

void main() {
  runApp(const OcrLabApp());
}

/// The OCR Lab: test real cards, mark what was read, keep only totals.
class OcrLabApp extends StatelessWidget {
  /// Creates the app.
  const OcrLabApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'OCR Lab',
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: const HomePage(),
    );
  }
}

/// Totals so far, and the button to test another card.
class HomePage extends StatefulWidget {
  /// Creates the page.
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final LabStore _store = LabStore();
  final TextEditingController _device = TextEditingController();
  Map<String, EgyptianIdReader>? _readers;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _store.load().then((_) {
      if (!mounted) return;
      _device.text = _store.device;
      setState(() {});
    });
    _loadReaders();
  }

  Future<void> _loadReaders() async {
    try {
      final readers = <String, EgyptianIdReader>{};
      for (final entry in labModels.entries) {
        try {
          readers[entry.key] =
              await EgyptianIdReader.create(models: entry.value);
        } catch (e) {
          // The comparison model isn't published to pub.dev; the bundled one
          // is enough.
          if (entry.value == OcrModels.bundled) rethrow;
        }
      }
      if (mounted) setState(() => _readers = readers);
    } catch (e) {
      if (mounted) setState(() => _loadError = '$e');
    }
  }

  @override
  void dispose() {
    _device.dispose();
    for (final reader in _readers?.values ?? const <EgyptianIdReader>[]) {
      reader.dispose();
    }
    super.dispose();
  }

  Future<void> _testCard() async {
    final readers = _readers;
    if (readers == null) return;
    final front = await captureCardSide(context, 'Front of the card');
    if (front == null || !mounted) return;
    final back = await captureCardSide(context, 'Back of the card');
    if (back == null || !mounted) return;
    final marks = await Navigator.of(context).push<CardMarks>(
      MaterialPageRoute(
        builder: (_) => RunPage(readers: readers, front: front, back: back),
      ),
    );
    if (marks != null) {
      _store.add(marks);
      await _store.save();
      if (mounted) setState(() {});
    }
  }

  Future<void> _copySummary() async {
    await Clipboard.setData(ClipboardData(text: _store.summary()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Summary copied (totals only)')),
    );
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset all totals?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Reset')),
        ],
      ),
    );
    if (ok == true) {
      _store.reset();
      await _store.save();
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _readers != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('OCR Lab'),
        actions: [
          IconButton(
              onPressed: _copySummary,
              icon: const Icon(Icons.copy),
              tooltip: 'Copy summary'),
          IconButton(
              onPressed: _reset,
              icon: const Icon(Icons.restart_alt),
              tooltip: 'Reset'),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Photos and read values stay on this phone and are discarded after '
            'each card. Only the totals below are kept.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _device,
            decoration: const InputDecoration(labelText: 'Device (model, RAM)'),
            onChanged: (v) {
              _store.device = v;
              _store.save();
            },
          ),
          const SizedBox(height: 16),
          if (_loadError != null)
            Text('Could not load models: $_loadError',
                style: const TextStyle(color: Colors.red))
          else if (!ready)
            const Row(children: [
              SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Text('Loading models…'),
            ]),
          const SizedBox(height: 8),
          SelectableText(_store.summary(),
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: ready ? _testCard : null,
        icon: const Icon(Icons.badge_outlined),
        label: const Text('Test a card'),
      ),
    );
  }
}
