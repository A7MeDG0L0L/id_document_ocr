// swift-tools-version: 5.9
// Swift Package Manager build of the iOS plugin (Flutter 3.44+ uses it by
// default). CocoaPods builds the same sources from ../id_document_ocr.podspec.

import PackageDescription

// ONNX Runtime 1.28.0, the static xcframework from Microsoft's
// Microsoft.ML.OnnxRuntime NuGet package (runtimes/ios/native), with only the
// iOS device and simulator slices kept. Licence: ../third_party/onnxruntime.
// The podspec downloads the same file and checks the same SHA-256.
let onnxRuntimeURL =
  "https://github.com/A7MeDG0L0L/id_document_ocr/releases/download/ort-ios-1.28.0/onnxruntime-1.28.0-ios.xcframework.zip"
let onnxRuntimeChecksum = "7764f95456dfe09cc33e087997a2795fbe8b6e1508ea5f98c5cf56954d3c37dd"

let package = Package(
  name: "id_document_ocr",
  platforms: [
    // ONNX Runtime's iOS framework is built for 15.1 and later.
    .iOS("15.1")
  ],
  products: [
    .library(name: "id-document-ocr", targets: ["id_document_ocr"])
  ],
  dependencies: [
    .package(name: "FlutterFramework", path: "../FlutterFramework")
  ],
  targets: [
    .target(
      name: "id_document_ocr",
      dependencies: [
        .product(name: "FlutterFramework", package: "FlutterFramework"),
        "onnxruntime",
      ],
      resources: [
        .process("PrivacyInfo.xcprivacy")
      ],
      cSettings: [
        .headerSearchPath("include/id_document_ocr")
      ],
      linkerSettings: [
        .linkedLibrary("c++")
      ]
    ),
    .binaryTarget(
      name: "onnxruntime",
      url: onnxRuntimeURL,
      checksum: onnxRuntimeChecksum
    ),
  ],
  cxxLanguageStandard: .cxx17
)
