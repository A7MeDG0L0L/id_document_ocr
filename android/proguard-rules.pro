# Applied to every app that uses this plugin (consumerProguardFiles).
#
# ONNX Runtime's native code looks up its Java classes by name through JNI
# (for example ai.onnxruntime.TensorInfo when it builds a result). R8 renames
# or strips them in release builds, and the first run then aborts the app with
# "JNI DETECTED ERROR ... java_class == null". Keep the whole package as is.
-keep class ai.onnxruntime.** { *; }
-keepclasseswithmembernames class ai.onnxruntime.** { native <methods>; }
-dontwarn ai.onnxruntime.**
