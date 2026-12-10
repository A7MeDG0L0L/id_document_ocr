import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The method channel shared with the Android plugin `IdDocumentOcrPlugin`.
const MethodChannel _channel = MethodChannel(
  'io.github.a7medg0l0l/id_document_ocr',
);

/// A float32 tensor in row-major order.
@immutable
class OrtTensor {
  /// Creates a tensor. [data] must hold the product of [shape] values.
  OrtTensor(this.data, this.shape)
      : assert(
          shape.fold<int>(1, (a, b) => a * b) == data.length,
          'data length ${data.length} does not match shape $shape',
        );

  /// The values, row-major.
  final Float32List data;

  /// The dimensions, outermost first.
  final List<int> shape;

  Map<String, Object> _toMessage() => <String, Object>{
        'data': data,
        'shape': Int64List.fromList(shape),
      };

  static OrtTensor _fromMessage(Object? message) {
    final map = message! as Map<Object?, Object?>;
    final data = map['data']! as Float32List;
    final shape = (map['shape']! as Int64List).toList();
    return OrtTensor(data, shape);
  }
}

/// Where a model's bytes come from.
@immutable
sealed class OrtModelSource {
  const OrtModelSource();

  /// A Flutter asset, by its asset key. Assets of this package use the
  /// `packages/id_document_ocr/...` prefix.
  const factory OrtModelSource.asset(String assetKey) = _AssetSource;

  /// A file on the device.
  const factory OrtModelSource.file(String path) = _FileSource;

  /// Raw model bytes, for example downloaded by the app.
  const factory OrtModelSource.bytes(Uint8List bytes) = _BytesSource;

  Map<String, Object> _toMessage();
}

final class _AssetSource extends OrtModelSource {
  const _AssetSource(this.assetKey);
  final String assetKey;
  @override
  Map<String, Object> _toMessage() => {'assetKey': assetKey};
}

final class _FileSource extends OrtModelSource {
  const _FileSource(this.path);
  final String path;
  @override
  Map<String, Object> _toMessage() => {'filePath': path};
}

final class _BytesSource extends OrtModelSource {
  const _BytesSource(this.bytes);
  final Uint8List bytes;
  @override
  Map<String, Object> _toMessage() => {'modelBytes': bytes};
}

/// One ONNX Runtime session on the native side.
///
/// Calls go through a platform channel, so they must be made from the root
/// isolate. Heavy pre- and post-processing can still run in other isolates;
/// only the tensors cross back to the root isolate.
class OrtSession {
  OrtSession._(this._id, this.inputNames, this.outputNames);

  final int _id;
  bool _closed = false;

  /// The model's input names, in model order.
  final List<String> inputNames;

  /// The model's output names, in model order.
  final List<String> outputNames;

  /// Loads a model and creates a session.
  ///
  /// [threads] sets ONNX Runtime's intra-op thread count. When null the
  /// plugin uses the number of CPU cores, at most 4. [config] passes session
  /// config entries straight to `SessionOptions.addConfigEntry`.
  static Future<OrtSession> create(
    OrtModelSource source, {
    int? threads,
    Map<String, String>? config,
  }) async {
    final reply = await _channel.invokeMapMethod<String, Object?>(
      'createSession',
      <String, Object>{
        ...source._toMessage(),
        if (threads != null) 'threads': threads,
        if (config != null) 'config': config,
      },
    );
    if (reply == null) {
      throw StateError('createSession returned no reply');
    }
    return OrtSession._(
      reply['id']! as int,
      (reply['inputs']! as List<Object?>).cast<String>(),
      (reply['outputs']! as List<Object?>).cast<String>(),
    );
  }

  /// Runs the model on [inputs], keyed by input name. Returns every float
  /// output, keyed by output name.
  Future<Map<String, OrtTensor>> run(Map<String, OrtTensor> inputs) async {
    if (_closed) {
      throw StateError('Session is closed');
    }
    final reply = await _channel.invokeMapMethod<String, Object?>(
      'run',
      <String, Object>{
        'id': _id,
        'inputs': {
          for (final entry in inputs.entries)
            entry.key: entry.value._toMessage(),
        },
      },
    );
    return {
      for (final entry in (reply ?? const <String, Object?>{}).entries)
        entry.key: OrtTensor._fromMessage(entry.value),
    };
  }

  /// Releases the native session. Calling [run] afterwards throws.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _channel.invokeMethod<void>('close', <String, Object>{'id': _id});
  }
}
