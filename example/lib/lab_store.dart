import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// How one recognizer and crop did on one card, as marked by the tester.
class RunMarks {
  /// Creates marks.
  const RunMarks({
    required this.nidCorrect,
    required this.nidFrontCorrect,
    required this.nidConfirmedByBack,
    required this.firstNameCorrect,
    required this.allNamesCorrect,
    required this.titleFound,
    required this.frontMillis,
    required this.backMillis,
    this.checkDigitHolds,
  });

  /// True: read and right. False: read but wrong (silently wrong). Null: unread.
  final bool? nidCorrect;

  /// The front alone gave a valid number and it was right.
  final bool nidFrontCorrect;

  /// Front and back gave the same valid number and it was right.
  final bool nidConfirmedByBack;

  /// The first name was read and right.
  final bool firstNameCorrect;

  /// First, second and third names were all read and right.
  final bool allNamesCorrect;

  /// The card's title was recognized.
  final bool titleFound;

  /// Time to read the front.
  final int frontMillis;

  /// Time to read the back.
  final int backMillis;

  /// For a correct national ID: whether the unofficial check-digit formula
  /// held. Null when the national ID was not read correctly.
  final bool? checkDigitHolds;
}

/// Marks for every recognizer and crop on one card, keyed by run name.
typedef CardMarks = Map<String, RunMarks>;

/// Running totals for one recognizer and crop.
class RunStats {
  int cards = 0;
  int nidCorrect = 0;
  int nidSilentlyWrong = 0;
  int nidUnread = 0;
  int nidFrontCorrect = 0;
  int nidConfirmedByBack = 0;
  int firstNameCorrect = 0;
  int allNamesCorrect = 0;
  int titleFound = 0;
  int checkDigitHolds = 0;
  int checkDigitChecked = 0;
  final List<int> frontMillis = [];
  final List<int> backMillis = [];

  void add(RunMarks m) {
    cards++;
    switch (m.nidCorrect) {
      case true:
        nidCorrect++;
      case false:
        nidSilentlyWrong++;
      case null:
        nidUnread++;
    }
    if (m.nidFrontCorrect) nidFrontCorrect++;
    if (m.nidConfirmedByBack) nidConfirmedByBack++;
    if (m.firstNameCorrect) firstNameCorrect++;
    if (m.allNamesCorrect) allNamesCorrect++;
    if (m.titleFound) titleFound++;
    if (m.checkDigitHolds != null) {
      checkDigitChecked++;
      if (m.checkDigitHolds!) checkDigitHolds++;
    }
    frontMillis.add(m.frontMillis);
    backMillis.add(m.backMillis);
  }

  static int p90(List<int> values) {
    if (values.isEmpty) return 0;
    final sorted = [...values]..sort();
    return sorted[
        math.min(sorted.length - 1, (sorted.length * 0.9).ceil() - 1)];
  }

  Map<String, Object> toJson() => {
        'cards': cards,
        'nidCorrect': nidCorrect,
        'nidSilentlyWrong': nidSilentlyWrong,
        'nidUnread': nidUnread,
        'nidFrontCorrect': nidFrontCorrect,
        'nidConfirmedByBack': nidConfirmedByBack,
        'firstNameCorrect': firstNameCorrect,
        'allNamesCorrect': allNamesCorrect,
        'titleFound': titleFound,
        'checkDigitHolds': checkDigitHolds,
        'checkDigitChecked': checkDigitChecked,
        'frontMillis': frontMillis,
        'backMillis': backMillis,
      };

  static RunStats fromJson(Map<String, Object?> json) {
    int read(String key) => (json[key] as int?) ?? 0;
    return RunStats()
      ..cards = read('cards')
      ..nidCorrect = read('nidCorrect')
      ..nidSilentlyWrong = read('nidSilentlyWrong')
      ..nidUnread = read('nidUnread')
      ..nidFrontCorrect = read('nidFrontCorrect')
      ..nidConfirmedByBack = read('nidConfirmedByBack')
      ..firstNameCorrect = read('firstNameCorrect')
      ..allNamesCorrect = read('allNamesCorrect')
      ..titleFound = read('titleFound')
      ..checkDigitHolds = read('checkDigitHolds')
      ..checkDigitChecked = read('checkDigitChecked')
      ..frontMillis.addAll(
          ((json['frontMillis'] as List<Object?>?) ?? const []).cast<int>())
      ..backMillis.addAll(
          ((json['backMillis'] as List<Object?>?) ?? const []).cast<int>());
  }
}

/// Totals per run, saved on the phone. Counts only: no photos, no values.
class LabStore {
  static const String _key = 'ocr_lab_stats_v2';
  static const String _deviceKey = 'ocr_lab_device_v1';

  final Map<String, RunStats> stats = {};
  String device = '';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    device = prefs.getString(_deviceKey) ?? '';
    final raw = prefs.getString(_key);
    if (raw == null) return;
    final decoded = (jsonDecode(raw) as Map<String, Object?>);
    stats
      ..clear()
      ..addAll({
        for (final e in decoded.entries)
          e.key: RunStats.fromJson((e.value as Map<String, Object?>)),
      });
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_deviceKey, device);
    await prefs.setString(_key,
        jsonEncode({for (final e in stats.entries) e.key: e.value.toJson()}));
  }

  void add(CardMarks marks) {
    for (final e in marks.entries) {
      stats.putIfAbsent(e.key, RunStats.new).add(e.value);
    }
  }

  void reset() => stats.clear();

  String summary() {
    String pct(int n, int of) =>
        of == 0 ? '-' : '$n/$of (${(100 * n / of).round()}%)';
    final out = StringBuffer()
      ..writeln('id_document_ocr OCR Lab')
      ..writeln('device: ${device.isEmpty ? '(not set)' : device}');
    if (stats.isEmpty) {
      out.writeln('No cards tested yet.');
      return out.toString();
    }
    for (final e in stats.entries) {
      final s = e.value;
      out
        ..writeln()
        ..writeln('[${e.key}]  cards ${s.cards}')
        ..writeln('  NID correct         ${pct(s.nidCorrect, s.cards)}')
        ..writeln('  NID silently wrong  ${s.nidSilentlyWrong}')
        ..writeln('  NID unread          ${s.nidUnread}')
        ..writeln('  NID front-only ok   ${pct(s.nidFrontCorrect, s.cards)}')
        ..writeln('  NID front == back   ${pct(s.nidConfirmedByBack, s.cards)}')
        ..writeln('  first name          ${pct(s.firstNameCorrect, s.cards)}')
        ..writeln('  all three names     ${pct(s.allNamesCorrect, s.cards)}')
        ..writeln('  title found         ${pct(s.titleFound, s.cards)}')
        ..writeln(
            '  check digit holds   ${pct(s.checkDigitHolds, s.checkDigitChecked)}')
        ..writeln(
            '  p90 front           ${(RunStats.p90(s.frontMillis) / 1000).toStringAsFixed(1)} s')
        ..writeln(
            '  p90 back            ${(RunStats.p90(s.backMillis) / 1000).toStringAsFixed(1)} s');
    }
    return out.toString();
  }
}
