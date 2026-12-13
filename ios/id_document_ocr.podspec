require 'digest'
require 'fileutils'
require 'tmpdir'

# ONNX Runtime 1.28.0 for iOS: the static xcframework from Microsoft's
# Microsoft.ML.OnnxRuntime NuGet package, device and simulator slices only.
# Too large for git and pub.dev, so it is downloaded once at `pod install` and
# checked against this SHA-256 (the same file and checksum as
# id_document_ocr/Package.swift, which Swift Package Manager builds use).
# Offline or mirrored builds: set ID_DOCUMENT_OCR_ORT_ZIP to a local copy or
# to another URL of the same file; the checksum is checked either way.
ort_version = '1.28.0'
ort_zip_url = "https://github.com/A7MeDG0L0L/id_document_ocr/releases/download/ort-ios-#{ort_version}/onnxruntime-#{ort_version}-ios.xcframework.zip"
ort_zip_sha256 = '7764f95456dfe09cc33e087997a2795fbe8b6e1508ea5f98c5cf56954d3c37dd'

# A closure, not a method: CocoaPods evaluates podspecs inside its own module.
fetch_onnxruntime = lambda do |frameworks_dir|
  framework = File.join(frameworks_dir, 'onnxruntime.xcframework')
  stamp = File.join(frameworks_dir, ".onnxruntime-#{ort_zip_sha256}")
  ready = lambda { File.exist?(stamp) && File.directory?(framework) }
  next if ready.call

  source = ENV['ID_DOCUMENT_OCR_ORT_ZIP'] || ort_zip_url
  cache_dir = File.join(Dir.home, 'Library', 'Caches', 'id_document_ocr')
  cached = File.join(cache_dir, "onnxruntime-#{ort_version}-ios.xcframework.zip")
  FileUtils.mkdir_p(cache_dir)

  # One install at a time (two apps, or a parallel CI job, sharing the cache
  # and the pub cache's copy of this package).
  File.open(File.join(cache_dir, '.lock'), File::CREAT | File::RDWR) do |lock|
    lock.flock(File::LOCK_EX)
    next if ready.call

    parent = File.dirname(frameworks_dir)
    unless File.writable?(parent)
      raise "id_document_ocr: cannot write ONNX Runtime into #{frameworks_dir}. " \
            'Make the pub cache writable, or run pod install once as its owner.'
    end

    valid = lambda { |path| File.exist?(path) && Digest::SHA256.file(path).hexdigest == ort_zip_sha256 }
    unless valid.call(cached)
      if File.exist?(source)
        FileUtils.cp(source, cached)
      else
        Pod::UI.puts "id_document_ocr: downloading ONNX Runtime #{ort_version} for iOS (33 MB)" if defined?(Pod::UI)
        partial = "#{cached}.#{Process.pid}.part"
        ok = system('curl', '--fail', '--location', '--silent', '--show-error',
                    '--retry', '3', '--output', partial, source)
        raise "id_document_ocr: could not download #{source}" unless ok
        FileUtils.mv(partial, cached)
      end
      unless valid.call(cached)
        FileUtils.rm_f(cached)
        raise "id_document_ocr: #{source} does not match the expected SHA-256 #{ort_zip_sha256}"
      end
    end

    FileUtils.rm_rf(framework)
    Dir.glob(File.join(frameworks_dir, '.onnxruntime-*')).each { |f| FileUtils.rm_f(f) }
    FileUtils.mkdir_p(frameworks_dir)
    Dir.mktmpdir do |tmp|
      raise 'id_document_ocr: could not unzip ONNX Runtime' unless system('ditto', '-x', '-k', cached, tmp)
      FileUtils.mv(File.join(tmp, 'onnxruntime.xcframework'), framework)
    end
    FileUtils.touch(stamp)
  end
end

fetch_onnxruntime.call(File.join(__dir__, 'Frameworks'))

Pod::Spec.new do |s|
  s.name             = 'id_document_ocr'
  s.version          = '0.1.0'
  s.summary          = 'On-device OCR for identity documents (PaddleOCR on ONNX Runtime).'
  s.homepage         = 'https://github.com/A7MeDG0L0L/id_document_ocr'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Ahmed Galal' => 'https://github.com/A7MeDG0L0L' }
  s.source           = { :path => '.' }
  s.source_files     = 'id_document_ocr/Sources/id_document_ocr/**/*.{h,mm}'
  s.public_header_files = 'id_document_ocr/Sources/id_document_ocr/include/**/*.h'
  s.resource_bundles = { 'id_document_ocr_privacy' => ['id_document_ocr/Sources/id_document_ocr/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.vendored_frameworks = 'Frameworks/onnxruntime.xcframework'
  s.platform         = :ios, '15.1'
  s.library          = 'c++'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++17',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
  }
end
