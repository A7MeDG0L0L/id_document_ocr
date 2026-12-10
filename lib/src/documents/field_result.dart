import 'package:flutter/foundation.dart';

/// Whether a field could be read.
enum FieldStatus {
  /// A value was read and passed every check for its field.
  read,

  /// Nothing trustworthy was read. Ask the user to type it.
  unread,
}

/// One field read from a document.
@immutable
class FieldResult<T> {
  /// A field that was read.
  const FieldResult.read(
    T this.value, {
    this.confidence = 0,
    this.votes = 1,
    this.reads = 1,
  })  : status = FieldStatus.read,
        raw = null;

  /// A field that could not be read. [raw] holds what the recognizer saw,
  /// for debugging only; never show it as the field's value.
  const FieldResult.unread({this.raw})
      : value = null,
        status = FieldStatus.unread,
        confidence = 0,
        votes = 0,
        reads = 0;

  /// The value, or null when unread.
  final T? value;

  /// Whether the field was read.
  final FieldStatus status;

  /// Mean recognizer probability behind the value, from 0 to 1.
  final double confidence;

  /// How many of the [reads] agreed on [value] (fields read more than once,
  /// such as the national ID number).
  final int votes;

  /// How many times the field was read.
  final int reads;

  /// Raw recognizer output for an unread field, for debugging.
  final String? raw;

  /// Whether a value was read.
  bool get isRead => status == FieldStatus.read;

  @override
  String toString() => isRead
      ? 'FieldResult.read($value, ${confidence.toStringAsFixed(2)}, $votes/$reads)'
      : 'FieldResult.unread()';
}
