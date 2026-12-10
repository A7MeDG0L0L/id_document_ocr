package io.github.a7medg0l0l.id_document_ocr;

import android.content.res.AssetManager;
import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.FloatBuffer;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OnnxValue;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtException;
import ai.onnxruntime.OrtSession;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.MethodChannel.MethodCallHandler;
import io.flutter.plugin.common.MethodChannel.Result;

/**
 * Runs ONNX models with ONNX Runtime for the Dart side of id_document_ocr.
 *
 * <p>Every session is created, run and closed on one background thread, so sessions are never
 * touched concurrently and the platform thread never blocks. Results are posted back on the
 * platform thread, as MethodChannel requires.
 */
public class IdDocumentOcrPlugin implements FlutterPlugin, MethodCallHandler {
  private static final String CHANNEL = "io.github.a7medg0l0l/id_document_ocr";
  private static final int MAX_DEFAULT_THREADS = 4;

  private final Handler mainHandler = new Handler(Looper.getMainLooper());
  private final Map<Integer, Session> sessions = new HashMap<>();

  private MethodChannel channel;
  private FlutterPluginBinding binding;
  private ExecutorService worker;
  private OrtEnvironment env;
  private int nextSessionId = 1;

  /** A session and the options it was created with. ONNX Runtime needs the options kept open. */
  private static final class Session {
    final OrtSession session;
    final OrtSession.SessionOptions options;

    Session(OrtSession session, OrtSession.SessionOptions options) {
      this.session = session;
      this.options = options;
    }

    void close() {
      try {
        session.close();
      } catch (OrtException ignored) {
        // Nothing useful to do while tearing down.
      }
      options.close();
    }
  }

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding flutterPluginBinding) {
    binding = flutterPluginBinding;
    worker = Executors.newSingleThreadExecutor(r -> new Thread(r, "id_document_ocr"));
    channel = new MethodChannel(flutterPluginBinding.getBinaryMessenger(), CHANNEL);
    channel.setMethodCallHandler(this);
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding flutterPluginBinding) {
    channel.setMethodCallHandler(null);
    channel = null;
    final ExecutorService closing = worker;
    worker = null;
    closing.execute(
        () -> {
          for (Session s : sessions.values()) {
            s.close();
          }
          sessions.clear();
        });
    closing.shutdown();
    binding = null;
  }

  @Override
  public void onMethodCall(@NonNull MethodCall call, @NonNull Result result) {
    final ExecutorService executor = worker;
    if (executor == null) {
      result.error("detached", "The plugin is detached from the engine.", null);
      return;
    }
    switch (call.method) {
      case "createSession":
        executor.execute(() -> reply(result, () -> createSession(call)));
        break;
      case "run":
        executor.execute(() -> reply(result, () -> run(call)));
        break;
      case "close":
        executor.execute(() -> reply(result, () -> close(call)));
        break;
      default:
        result.notImplemented();
    }
  }

  private interface Work {
    Object perform() throws Exception;
  }

  private void reply(Result result, Work work) {
    try {
      final Object value = work.perform();
      mainHandler.post(() -> result.success(value));
    } catch (OrtException e) {
      mainHandler.post(() -> result.error("ort_error", e.getMessage(), null));
    } catch (IOException e) {
      mainHandler.post(() -> result.error("io_error", e.getMessage(), null));
    } catch (IllegalArgumentException e) {
      mainHandler.post(() -> result.error("bad_args", e.getMessage(), null));
    } catch (Exception e) {
      mainHandler.post(() -> result.error("error", String.valueOf(e), null));
    }
  }

  private Map<String, Object> createSession(MethodCall call) throws Exception {
    final String assetKey = call.argument("assetKey");
    final String filePath = call.argument("filePath");
    final byte[] modelBytes = call.argument("modelBytes");
    final Integer threads = call.argument("threads");
    final Map<String, String> config = call.argument("config");

    final byte[] model;
    if (modelBytes != null) {
      model = modelBytes;
    } else if (assetKey != null) {
      model = readAsset(assetKey);
    } else if (filePath != null) {
      model = readStream(new FileInputStream(filePath));
    } else {
      throw new IllegalArgumentException("Pass one of assetKey, filePath or modelBytes.");
    }

    if (env == null) {
      env = OrtEnvironment.getEnvironment();
    }
    final OrtSession.SessionOptions options = new OrtSession.SessionOptions();
    try {
      options.setIntraOpNumThreads(threadCount(threads));
      if (config != null) {
        for (Map.Entry<String, String> entry : config.entrySet()) {
          options.addConfigEntry(entry.getKey(), entry.getValue());
        }
      }
      final OrtSession session = env.createSession(model, options);
      final int id = nextSessionId++;
      sessions.put(id, new Session(session, options));

      final Map<String, Object> reply = new HashMap<>();
      reply.put("id", id);
      reply.put("inputs", new ArrayList<>(session.getInputNames()));
      reply.put("outputs", new ArrayList<>(session.getOutputNames()));
      return reply;
    } catch (Exception e) {
      options.close();
      throw e;
    }
  }

  private Map<String, Object> run(MethodCall call) throws OrtException {
    final Integer id = call.argument("id");
    final Map<String, Map<String, Object>> inputs = call.argument("inputs");
    final Session holder = id == null ? null : sessions.get(id);
    if (holder == null) {
      throw new IllegalArgumentException("Unknown or closed session: " + id);
    }
    if (inputs == null || inputs.isEmpty()) {
      throw new IllegalArgumentException("No inputs.");
    }

    final Map<String, OnnxTensor> feed = new HashMap<>();
    try {
      for (Map.Entry<String, Map<String, Object>> entry : inputs.entrySet()) {
        final float[] data = (float[]) entry.getValue().get("data");
        final long[] shape = (long[]) entry.getValue().get("shape");
        if (data == null || shape == null) {
          throw new IllegalArgumentException("Input " + entry.getKey() + " needs data and shape.");
        }
        feed.put(entry.getKey(), OnnxTensor.createTensor(env, FloatBuffer.wrap(data), shape));
      }

      try (OrtSession.Result outputs = holder.session.run(feed)) {
        final Map<String, Object> reply = new HashMap<>();
        for (Map.Entry<String, OnnxValue> output : outputs) {
          if (!(output.getValue() instanceof OnnxTensor)) {
            continue;
          }
          final OnnxTensor tensor = (OnnxTensor) output.getValue();
          final FloatBuffer buffer = tensor.getFloatBuffer();
          if (buffer == null) {
            continue; // Not a float tensor.
          }
          final float[] values = new float[buffer.remaining()];
          buffer.get(values);
          final Map<String, Object> out = new HashMap<>();
          out.put("data", values);
          out.put("shape", tensor.getInfo().getShape());
          reply.put(output.getKey(), out);
        }
        return reply;
      }
    } finally {
      for (OnnxTensor tensor : feed.values()) {
        tensor.close();
      }
    }
  }

  private Object close(MethodCall call) {
    final Integer id = call.argument("id");
    final Session holder = id == null ? null : sessions.remove(id);
    if (holder != null) {
      holder.close();
    }
    return null;
  }

  private byte[] readAsset(String assetKey) throws IOException {
    final FlutterPluginBinding b = binding;
    if (b == null) {
      throw new IOException("The plugin is detached from the engine.");
    }
    final String path = b.getFlutterAssets().getAssetFilePathByName(assetKey);
    final AssetManager assets = b.getApplicationContext().getAssets();
    return readStream(assets.open(path));
  }

  private static byte[] readStream(InputStream in) throws IOException {
    try (InputStream stream = in;
        ByteArrayOutputStream out = new ByteArrayOutputStream()) {
      final byte[] chunk = new byte[64 * 1024];
      int n;
      while ((n = stream.read(chunk)) != -1) {
        out.write(chunk, 0, n);
      }
      return out.toByteArray();
    }
  }

  private static int threadCount(Integer requested) {
    if (requested != null && requested > 0) {
      return requested;
    }
    return Math.max(1, Math.min(MAX_DEFAULT_THREADS, Runtime.getRuntime().availableProcessors()));
  }
}
