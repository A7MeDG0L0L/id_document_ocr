import 'package:flutter/material.dart';
import 'package:id_document_ocr/id_document_ocr.dart';

import 'capture.dart';
import 'lab_store.dart';

enum _Field { firstName, secondName, thirdName, nationalId }

extension on _Field {
  String get label => switch (this) {
        _Field.firstName => 'First name',
        _Field.secondName => 'Second name',
        _Field.thirdName => 'Third name',
        _Field.nationalId => 'National ID',
      };
}

/// Reads the card with every recognizer and crop, then asks the tester to
/// mark each distinct value once. Pops the [CardMarks]; nothing else leaves.
class RunPage extends StatefulWidget {
  /// Creates the page.
  const RunPage(
      {super.key,
      required this.readers,
      required this.front,
      required this.back});

  /// The recognizers to compare, by name.
  final Map<String, EgyptianIdReader> readers;

  /// The front photo and crop.
  final CapturedSide front;

  /// The back photo and crop.
  final CapturedSide back;

  @override
  State<RunPage> createState() => _RunPageState();
}

class _RunPageState extends State<RunPage> {
  final Map<String, EgyptianIdResult> _results = {};
  final Map<_Field, Map<String, bool?>> _marks = {
    for (final f in _Field.values) f: {}
  };
  String _progress = 'Starting…';
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    try {
      for (final reader in widget.readers.entries) {
        for (final loose in [false, true]) {
          final name = '${reader.key} · ${loose ? 'loose crop' : 'tight crop'}';
          setState(() => _progress = 'Reading: $name');
          final front = await reader.value.readFront(
            widget.front.bytes,
            cardRegion: loose ? widget.front.looseRegion : widget.front.region,
          );
          final back = await reader.value.readBack(
            widget.back.bytes,
            cardRegion: loose ? widget.back.looseRegion : widget.back.region,
          );
          final result = EgyptianIdResult.merge(front, back);
          _results[name] = result;
          _collect(result);
        }
      }
      if (mounted) setState(() => _progress = '');
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  void _collect(EgyptianIdResult r) {
    void add(_Field f, String? v) {
      if (v != null && v.isNotEmpty) _marks[f]!.putIfAbsent(v, () => null);
    }

    add(_Field.firstName, r.firstName.value);
    add(_Field.secondName, r.secondName.value);
    add(_Field.thirdName, r.thirdName.value);
    add(_Field.nationalId, r.nationalId.value?.digits);
    add(_Field.nationalId, r.front.nationalId.value?.digits);
    add(_Field.nationalId, r.back?.nationalId.value?.digits);
  }

  bool get _allMarked =>
      _marks.values.every((m) => m.values.every((v) => v != null));

  bool _ok(_Field f, String? value) =>
      value != null && _marks[f]![value] == true;

  CardMarks _buildMarks() {
    return {
      for (final e in _results.entries)
        e.key: () {
          final r = e.value;
          final nid = r.nationalId.value?.digits;
          return RunMarks(
            nidCorrect: nid == null ? null : _ok(_Field.nationalId, nid),
            nidFrontCorrect:
                _ok(_Field.nationalId, r.front.nationalId.value?.digits),
            nidConfirmedByBack:
                r.nationalIdMatchesBack == true && _ok(_Field.nationalId, nid),
            firstNameCorrect: _ok(_Field.firstName, r.firstName.value),
            allNamesCorrect: _ok(_Field.firstName, r.firstName.value) &&
                _ok(_Field.secondName, r.secondName.value) &&
                _ok(_Field.thirdName, r.thirdName.value),
            titleFound: r.front.titleFound,
            frontMillis: r.front.elapsed.inMilliseconds,
            backMillis: r.back?.elapsed.inMilliseconds ?? 0,
            checkDigitHolds: nid != null && _ok(_Field.nationalId, nid)
                ? r.nationalId.value!.checkDigitMatches
                : null,
          );
        }(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final busy = _progress.isNotEmpty && _error == null;
    return Scaffold(
      appBar: AppBar(title: const Text('Mark what was read')),
      body: _error != null
          ? Padding(
              padding: const EdgeInsets.all(16), child: Text('Failed: $_error'))
          : busy
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(_progress, textAlign: TextAlign.center),
                  ]),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Text(
                        'Compare each value with the card. Tap ✓ when it is exactly right, ✗ otherwise.'),
                    for (final field in _Field.values) ..._fieldSection(field),
                    const Divider(height: 32),
                    for (final e in _results.entries) _runCard(e.key, e.value),
                  ],
                ),
      bottomNavigationBar: busy || _error != null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton(
                  onPressed: _allMarked
                      ? () => Navigator.pop(context, _buildMarks())
                      : null,
                  child: Text(_allMarked
                      ? 'Save totals and discard photos'
                      : 'Mark every value to save'),
                ),
              ),
            ),
    );
  }

  List<Widget> _fieldSection(_Field field) {
    final values = _marks[field]!;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 4),
        child:
            Text(field.label, style: Theme.of(context).textTheme.titleMedium),
      ),
      if (values.isEmpty) const Text('Nothing read by any recognizer.'),
      for (final value in values.keys)
        Row(children: [
          Expanded(
            child: Directionality(
              textDirection: field == _Field.nationalId
                  ? TextDirection.ltr
                  : TextDirection.rtl,
              child: Text(value, style: const TextStyle(fontSize: 18)),
            ),
          ),
          SegmentedButton<bool>(
            emptySelectionAllowed: true,
            segments: const [
              ButtonSegment(value: true, label: Text('✓')),
              ButtonSegment(value: false, label: Text('✗')),
            ],
            selected: {if (values[value] != null) values[value]!},
            onSelectionChanged: (s) =>
                setState(() => values[value] = s.isEmpty ? null : s.first),
          ),
        ]),
    ];
  }

  Widget _runCard(String name, EgyptianIdResult r) {
    String show(FieldResult<Object> f, String? v) =>
        f.isRead ? (v ?? '') : '— unread';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
          Text('names: ${show(r.firstName, r.firstName.value)} | '
              '${show(r.secondName, r.secondName.value)} | ${show(r.thirdName, r.thirdName.value)}'),
          Text('NID: ${show(r.nationalId, r.nationalId.value?.digits)}  '
              '(front ${r.front.nationalId.isRead ? 'valid' : 'unread'}, '
              'back ${r.back?.nationalId.isRead == true ? 'valid' : 'unread'}, '
              'match ${r.nationalIdMatchesBack ?? '-'})'),
          Text('title found: ${r.front.titleFound} · '
              'front ${r.front.elapsed.inMilliseconds} ms · back ${r.back?.elapsed.inMilliseconds ?? 0} ms'),
        ]),
      ),
    );
  }
}
