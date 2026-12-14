package io.github.a7medg0l0l.id_document_ocr;

import android.content.res.AssetManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.media.ExifInterface;
import android.os.Handler;
import android.os.Looper;

import androidx.annotation.NonNull;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.ByteBuffer;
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
 * Runs ONNX models with ONNX Runtime for the Dart side of id_document_ocr, and decodes photos
 * to RGBA on the CPU.
 *
 * <p>Every session is created, run and closed on one background thread, so sessions are never
 * touched concurrently and the platform thread never blocks. Photos are decoded on a second
 * background thread, so a decode never waits behind a model run. Results are posted back on the
 * platform thread, as MethodChannel requires.
 *
 * <p>The decode exists because Flutter's Impeller renderer on OpenGL ES (the fallback on Exynos,
 * older MediaTek, Huawei and some Mali phones) can abort the app when a decoded {@code ui.Image}
 * is resized or read back on the GPU (flutter#195319). It is intermittent and needs no camera.
 */
public class IdDocumentOcrPlugin implements FlutterPlugin, MethodCallHandler {
  private static final String CHANNEL = "io.github.a7medg0l0l/id_document_ocr";
  private static final int MAX_DEFAULT_THREADS = 4;

  private final Handler mainHandler = new Handler(Looper.getMainLooper());
  private final Map<Integer, Session> sessions = new HashMap<>();

  private MethodChannel channel;
  private FlutterPluginBinding binding;
  private ExecutorService worker;
  private ExecutorService decoder;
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
    decoder = Executors.newSingleThreadExecutor(r -> new Thread(r, "id_document_ocr_decode"));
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
    if (decoder != null) {
      decoder.shutdown();
      decoder = null;
    }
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
      case "decodeRgba":
        final ExecutorService decodes = decoder;
        if (decodes == null) {
          result.error("detached", "The plugin is detached from the engine.", null);
          return;
        }
        decodes.execute(() -> reply(result, () -> decodeRgba(call)));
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
      mainHandler.post(
          () -> {
            try {
              result.success(value);
            } catch (OutOfMemoryError e) {
              // Encoding the reply copies it on this thread; answer with an error, not a crash.
              result.error("io_error", "Not enough memory to return the result.", null);
            }
          });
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

  /**
   * Decodes {@code bytes} (an encoded image) to RGBA on the CPU, upright: with its EXIF
   * orientation applied, as Flutter shows it. {@code targetWidth} above zero scales it to that
   * width, the height following as {@code dart:ui} computes it ({@code targetWidth ~/ (width /
   * height)}); otherwise it keeps its size.
   */
  private Map<String, Object> decodeRgba(MethodCall call) throws IOException {
    try {
      return decodeRgbaOrThrow(call);
    } catch (OutOfMemoryError e) {
      // An Error would end the decode thread, and Android ends the app for an uncaught one.
      throw new IOException("Not enough memory to decode the image.");
    }
  }

  private Map<String, Object> decodeRgbaOrThrow(MethodCall call) throws IOException {
    final byte[] bytes = call.argument("bytes");
    final Integer requestedWidth = call.argument("targetWidth");
    if (bytes == null || bytes.length == 0) {
      throw new IllegalArgumentException("No image bytes.");
    }

    final BitmapFactory.Options bounds = new BitmapFactory.Options();
    bounds.inJustDecodeBounds = true;
    BitmapFactory.decodeByteArray(bytes, 0, bytes.length, bounds);
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
      throw new IOException("Not an image this device can decode.");
    }

    final int orientation = exifOrientation(bytes);
    final boolean swaps = orientation >= ExifInterface.ORIENTATION_TRANSPOSE;
    final int uprightWidth = swaps ? bounds.outHeight : bounds.outWidth;
    final int uprightHeight = swaps ? bounds.outWidth : bounds.outHeight;
    final boolean scaled = requestedWidth != null && requestedWidth > 0;
    final int width = scaled ? requestedWidth : uprightWidth;
    // dart:ui's rule when only a width is given; without one the size stays as it is.
    final int height =
        scaled
            ? Math.max(1, (int) (width / ((double) uprightWidth / uprightHeight)))
            : uprightHeight;
    final long budget = maxPixels();
    if ((long) width * height > budget) {
      throw new IOException(
          "The image is too large to decode at "
              + width
              + "x"
              + height
              + " (at most "
              + budget
              + " pixels here); pass a smaller targetWidth.");
    }

    // Decode at the smallest power-of-two reduction still at least the target size, so the
    // final scale is under 2x and bilinear filtering keeps the detail.
    int sample = 1;
    while (uprightWidth / (sample * 2) >= width && uprightHeight / (sample * 2) >= height) {
      sample *= 2;
    }
    final BitmapFactory.Options options = new BitmapFactory.Options();
    options.inSampleSize = sample;
    options.inPreferredConfig = Bitmap.Config.ARGB_8888;
    final Bitmap decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
    if (decoded == null) {
      throw new IOException("Could not decode the image.");
    }

    final Bitmap upright = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888);
    try {
      final int dw = decoded.getWidth();
      final int dh = decoded.getHeight();
      final Matrix matrix = orientationMatrix(orientation, dw, dh);
      final float shownWidth = swaps ? dh : dw;
      final float shownHeight = swaps ? dw : dh;
      matrix.postScale(width / shownWidth, height / shownHeight);
      new Canvas(upright).drawBitmap(decoded, matrix, new Paint(Paint.FILTER_BITMAP_FLAG));

      // ARGB_8888 is laid out R, G, B, A in memory, which is what Dart's RgbaImage holds.
      final ByteBuffer pixels = ByteBuffer.allocate(width * height * 4);
      upright.copyPixelsToBuffer(pixels);

      final Map<String, Object> reply = new HashMap<>();
      reply.put("width", width);
      reply.put("height", height);
      reply.put("pixels", pixels.array());
      return reply;
    } finally {
      decoded.recycle();
      upright.recycle();
    }
  }

  /**
   * The most pixels one decode may return. The reply is copied a few times on its way to Dart,
   * on the platform thread, so it is held to an eighth of the app's heap.
   */
  private static long maxPixels() {
    return Runtime.getRuntime().maxMemory() / 8 / 4;
  }

  /** The EXIF orientation of {@code bytes}, or normal when it has none or can't be read. */
  private static int exifOrientation(byte[] bytes) {
    try (InputStream in = new ByteArrayInputStream(bytes)) {
      final int value =
          new ExifInterface(in)
              .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL);
      return value >= ExifInterface.ORIENTATION_NORMAL && value <= ExifInterface.ORIENTATION_ROTATE_270
          ? value
          : ExifInterface.ORIENTATION_NORMAL;
    } catch (IOException | RuntimeException e) {
      return ExifInterface.ORIENTATION_NORMAL;
    }
  }

  /**
   * Maps a stored {@code width} by {@code height} image onto its upright frame, with the origin
   * at the upright image's top left.
   */
  static Matrix orientationMatrix(int orientation, int width, int height) {
    final Matrix m = new Matrix();
    switch (orientation) {
      case ExifInterface.ORIENTATION_FLIP_HORIZONTAL: // (x, y) -> (w - x, y)
        m.postScale(-1, 1);
        m.postTranslate(width, 0);
        break;
      case ExifInterface.ORIENTATION_ROTATE_180: // (x, y) -> (w - x, h - y)
        m.postRotate(180);
        m.postTranslate(width, height);
        break;
      case ExifInterface.ORIENTATION_FLIP_VERTICAL: // (x, y) -> (x, h - y)
        m.postScale(1, -1);
        m.postTranslate(0, height);
        break;
      case ExifInterface.ORIENTATION_TRANSPOSE: // (x, y) -> (y, x)
        m.postRotate(90);
        m.postScale(-1, 1);
        break;
      case ExifInterface.ORIENTATION_ROTATE_90: // (x, y) -> (h - y, x)
        m.postRotate(90);
        m.postTranslate(height, 0);
        break;
      case ExifInterface.ORIENTATION_TRANSVERSE: // (x, y) -> (h - y, w - x)
        m.postRotate(-90);
        m.postScale(-1, 1);
        m.postTranslate(height, width);
        break;
      case ExifInterface.ORIENTATION_ROTATE_270: // (x, y) -> (y, w - x)
        m.postRotate(-90);
        m.postTranslate(0, width);
        break;
      default:
        break;
    }
    return m;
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
