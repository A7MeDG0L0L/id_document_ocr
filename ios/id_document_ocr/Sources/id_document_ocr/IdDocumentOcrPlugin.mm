#import "IdDocumentOcrPlugin.h"

#include <onnxruntime/onnxruntime_cxx_api.h>

#include <algorithm>
#include <memory>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

// Mirrors android/.../IdDocumentOcrPlugin.java: same channel, same calls.
// Every session is created, run and closed on one serial queue; replies go
// back on the main queue.
@implementation IdDocumentOcrPlugin {
  NSObject<FlutterPluginRegistrar>* _registrar;
  dispatch_queue_t _queue;
  std::unique_ptr<Ort::Env> _env;
  std::unordered_map<int, std::unique_ptr<Ort::Session>> _sessions;
  int _nextId;
}

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  FlutterMethodChannel* channel =
      [FlutterMethodChannel methodChannelWithName:@"io.github.a7medg0l0l/id_document_ocr"
                                  binaryMessenger:[registrar messenger]];
  IdDocumentOcrPlugin* instance = [[IdDocumentOcrPlugin alloc] initWithRegistrar:registrar];
  [registrar addMethodCallDelegate:instance channel:channel];
}

- (instancetype)initWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
  if ((self = [super init])) {
    _registrar = registrar;
    _queue = dispatch_queue_create("id_document_ocr", DISPATCH_QUEUE_SERIAL);
    _nextId = 1;
  }
  return self;
}

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
  NSString* method = call.method;
  if (![method isEqualToString:@"createSession"] && ![method isEqualToString:@"run"] &&
      ![method isEqualToString:@"close"]) {
    result(FlutterMethodNotImplemented);
    return;
  }
  dispatch_async(_queue, ^{
    id value = nil;
    FlutterError* error = nil;
    try {
      if ([method isEqualToString:@"createSession"]) {
        value = [self createSession:call.arguments error:&error];
      } else if ([method isEqualToString:@"run"]) {
        value = [self run:call.arguments error:&error];
      } else {
        NSNumber* sid = call.arguments[@"id"];
        if (sid != nil) self->_sessions.erase(sid.intValue);
      }
    } catch (const Ort::Exception& e) {
      error = [FlutterError errorWithCode:@"ort_error"
                                  message:[NSString stringWithUTF8String:e.what()]
                                  details:nil];
    } catch (const std::exception& e) {
      error = [FlutterError errorWithCode:@"error"
                                  message:[NSString stringWithUTF8String:e.what()]
                                  details:nil];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      result(error != nil ? error : value);
    });
  });
}

- (NSData*)modelData:(NSDictionary*)args error:(FlutterError**)error {
  FlutterStandardTypedData* bytes = args[@"modelBytes"];
  if ([bytes isKindOfClass:[FlutterStandardTypedData class]]) return bytes.data;
  NSString* path = nil;
  NSString* assetKey = args[@"assetKey"];
  if ([assetKey isKindOfClass:[NSString class]]) {
    NSString* key = [_registrar lookupKeyForAsset:assetKey];
    path = [[NSBundle mainBundle] pathForResource:key ofType:nil];
  } else if ([args[@"filePath"] isKindOfClass:[NSString class]]) {
    path = args[@"filePath"];
  }
  NSData* data = path != nil ? [NSData dataWithContentsOfFile:path] : nil;
  if (data == nil) {
    *error = [FlutterError errorWithCode:@"io_error"
                                 message:@"Model not found (pass assetKey, filePath or modelBytes)."
                                 details:nil];
  }
  return data;
}

- (NSDictionary*)createSession:(NSDictionary*)args error:(FlutterError**)error {
  NSData* model = [self modelData:args error:error];
  if (model == nil) return nil;
  if (!_env) {
    _env = std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_WARNING, "id_document_ocr");
  }
  Ort::SessionOptions options;
  NSNumber* threads = args[@"threads"];
  int count = [threads isKindOfClass:[NSNumber class]] && threads.intValue > 0
                  ? threads.intValue
                  : std::max(1, std::min(4, (int)std::thread::hardware_concurrency()));
  options.SetIntraOpNumThreads(count);
  NSDictionary* config = args[@"config"];
  if ([config isKindOfClass:[NSDictionary class]]) {
    for (NSString* key in config) {
      options.AddConfigEntry(key.UTF8String, [config[key] UTF8String]);
    }
  }
  auto session = std::make_unique<Ort::Session>(*_env, model.bytes, model.length, options);

  Ort::AllocatorWithDefaultOptions allocator;
  NSMutableArray* inputs = [NSMutableArray array];
  for (size_t i = 0; i < session->GetInputCount(); i++) {
    [inputs addObject:@(session->GetInputNameAllocated(i, allocator).get())];
  }
  NSMutableArray* outputs = [NSMutableArray array];
  for (size_t i = 0; i < session->GetOutputCount(); i++) {
    [outputs addObject:@(session->GetOutputNameAllocated(i, allocator).get())];
  }
  int sid = _nextId++;
  _sessions[sid] = std::move(session);
  return @{@"id" : @(sid), @"inputs" : inputs, @"outputs" : outputs};
}

- (NSDictionary*)run:(NSDictionary*)args error:(FlutterError**)error {
  NSNumber* sid = args[@"id"];
  auto found = sid != nil ? _sessions.find(sid.intValue) : _sessions.end();
  if (found == _sessions.end()) {
    *error = [FlutterError errorWithCode:@"bad_args" message:@"Unknown or closed session." details:nil];
    return nil;
  }
  Ort::Session& session = *found->second;
  NSDictionary* inputs = args[@"inputs"];

  Ort::MemoryInfo memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  std::vector<std::string> inputNames;
  std::vector<std::vector<float>> buffers;
  std::vector<std::vector<int64_t>> shapes;
  buffers.reserve(inputs.count);
  shapes.reserve(inputs.count);
  std::vector<Ort::Value> values;
  for (NSString* name in inputs) {
    NSDictionary* tensor = inputs[name];
    FlutterStandardTypedData* data = tensor[@"data"];
    FlutterStandardTypedData* shape = tensor[@"shape"];
    const float* f = (const float*)data.data.bytes;
    buffers.emplace_back(f, f + data.data.length / sizeof(float));
    const int64_t* s = (const int64_t*)shape.data.bytes;
    shapes.emplace_back(s, s + shape.data.length / sizeof(int64_t));
    inputNames.emplace_back(name.UTF8String);
    values.push_back(Ort::Value::CreateTensor<float>(memory, buffers.back().data(),
                                                     buffers.back().size(), shapes.back().data(),
                                                     shapes.back().size()));
  }
  std::vector<const char*> inNames;
  for (auto& n : inputNames) inNames.push_back(n.c_str());

  Ort::AllocatorWithDefaultOptions allocator;
  std::vector<std::string> outputNames;
  for (size_t i = 0; i < session.GetOutputCount(); i++) {
    outputNames.emplace_back(session.GetOutputNameAllocated(i, allocator).get());
  }
  std::vector<const char*> outNames;
  for (auto& n : outputNames) outNames.push_back(n.c_str());

  auto outs = session.Run(Ort::RunOptions{nullptr}, inNames.data(), values.data(), values.size(),
                          outNames.data(), outNames.size());

  NSMutableDictionary* reply = [NSMutableDictionary dictionary];
  for (size_t i = 0; i < outs.size(); i++) {
    if (!outs[i].IsTensor()) continue;
    auto info = outs[i].GetTensorTypeAndShapeInfo();
    if (info.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) continue;
    std::vector<int64_t> shape = info.GetShape();
    size_t count = info.GetElementCount();
    NSData* bytes = [NSData dataWithBytes:outs[i].GetTensorData<float>() length:count * sizeof(float)];
    NSData* dims = [NSData dataWithBytes:shape.data() length:shape.size() * sizeof(int64_t)];
    reply[@(outputNames[i].c_str())] = @{
      @"data" : [FlutterStandardTypedData typedDataWithFloat32:bytes],
      @"shape" : [FlutterStandardTypedData typedDataWithInt64:dims],
    };
  }
  return reply;
}

@end
