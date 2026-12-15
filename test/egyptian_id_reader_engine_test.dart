import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_document_ocr/id_document_ocr.dart';

const _channel = MethodChannel('io.github.a7medg0l0l/id_document_ocr');

const _models = OcrModels(
  detector: OrtModelSource.asset('det'),
  recognizer: OrtModelSource.asset('rec'),
  dictionaryAsset: 'assets/models/ppocrv5_arabic_dict_v1.txt',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<String> calls;

  setUp(() {
    calls = [];
    var nextId = 0;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      switch (call.method) {
        case 'createSession':
          calls.add('create ${args['assetKey']}');
          return <String, Object?>{
            'id': nextId++,
            'inputs': ['x'],
            'outputs': ['y'],
          };
        case 'close':
          calls.add('close ${args['id']}');
          return null;
      }
      throw MissingPluginException(call.method);
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test('a reader made withEngine loads no models and leaves the engine open',
      () async {
    final engine = await PaddleOcrEngine.create(models: _models);
    expect(calls, ['create det', 'create rec']);

    final reader = EgyptianIdReader.withEngine(engine);
    await reader.dispose();
    expect(calls, ['create det', 'create rec'], reason: 'nothing closed');

    await engine.dispose();
    expect(calls, ['create det', 'create rec', 'close 0', 'close 1']);
  });

  test('a reader made with create owns its engine and closes it', () async {
    final reader = await EgyptianIdReader.create(models: _models);
    expect(calls, ['create det', 'create rec']);

    await reader.dispose();
    expect(calls, ['create det', 'create rec', 'close 0', 'close 1']);
  });

  test('withEngine keeps the layout and field-finding options', () async {
    final engine = await PaddleOcrEngine.create(models: _models);
    const layout = EgyptianIdLayout(
      nameBlock: Rect.fromLTWH(0.4, 0.2, 0.6, 0.3),
      frontNationalId: Rect.fromLTWH(0.4, 0.7, 0.6, 0.2),
      backNationalId: Rect.fromLTWH(0.4, 0, 0.5, 0.2),
      title: Rect.fromLTWH(0.4, 0, 0.4, 0.2),
    );
    final reader = EgyptianIdReader.withEngine(engine,
        layout: layout, findFieldsByContent: false);
    expect(reader.layout, same(layout));
    expect(EgyptianIdReader.withEngine(engine).layout,
        same(EgyptianIdLayout.standard));
    expect(reader.findFieldsByContent, isFalse);
    expect(EgyptianIdReader.withEngine(engine).findFieldsByContent, isTrue);
  });
}
