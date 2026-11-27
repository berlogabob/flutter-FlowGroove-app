import AVFoundation
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerAudioChannel(engineBridge.applicationRegistrar.messenger())
  }
}

// shortcut: the same code as the Mac's (macos/Runner/MainFlutterWindow.swift).
// Two copies until the converter is written, which both need: one file in
// both targets then.

/// The part of the Android `com.flowgroove/audio` channel that iOS needs:
/// `decodePcm`, for the click engine, the analysis and the waveform. The
/// system's decoder reads the app's own AAC and resamples every file to the
/// rate asked for; the app's other reader does neither.
private func registerAudioChannel(_ messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(name: "com.flowgroove/audio", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    guard call.method == "decodePcm",
      let arguments = call.arguments as? [String: Any],
      let path = arguments["in"] as? String,
      let sampleRate = arguments["sampleRate"] as? Int
    else {
      result(FlutterMethodNotImplemented)
      return
    }
    let stereo = (arguments["channels"] as? Int ?? 1) == 2
    // Minutes of audio: never on the main thread.
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let pcm = try decodePcm(path: path, sampleRate: Double(sampleRate), stereo: stereo)
        DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: pcm)) }
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "audio_error", message: error.localizedDescription, details: nil))
        }
      }
    }
  }
}

private func audioError(_ message: String) -> NSError {
  NSError(domain: "com.flowgroove.audio", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

/// Whole file as 16-bit little-endian PCM at `sampleRate`, resampled by the
/// system's converter. Mono is every channel averaged into one; stereo is the
/// first two channels interleaved, a single channel on both sides.
private func decodePcm(path: String, sampleRate: Double, stereo: Bool) throws -> Data {
  let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
  let source = file.processingFormat
  // Same channels out as in: the mix to mono is done here, so that it is an
  // average on every system and not whatever the converter's default is.
  guard
    let target = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
      channels: source.channelCount, interleaved: false),
    let converter = AVAudioConverter(from: source, to: target),
    let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 16384),
    let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 16384)
  else { throw audioError("cannot convert this audio") }

  var pcm = Data()
  var readError: Error?
  while true {
    var convertError: NSError?
    let status = converter.convert(to: output, error: &convertError) { _, inputStatus in
      if readError != nil || file.framePosition >= file.length {
        inputStatus.pointee = .endOfStream
        return nil
      }
      do {
        try file.read(into: input)
      } catch {
        readError = error
        inputStatus.pointee = .endOfStream
        return nil
      }
      if input.frameLength == 0 {
        inputStatus.pointee = .endOfStream
        return nil
      }
      inputStatus.pointee = .haveData
      return input
    }
    if let error = readError ?? convertError { throw error }
    if status == .error { throw audioError("conversion failed") }

    let frames = Int(output.frameLength)
    if frames > 0, let channels = output.floatChannelData {
      let count = Int(target.channelCount)
      func sample(_ value: Float) -> Int16 { Int16((max(-1, min(1, value)) * 32767).rounded()) }
      if stereo {
        var both = [Int16](repeating: 0, count: frames * 2)
        let right = count > 1 ? 1 : 0
        for frame in 0..<frames {
          both[frame * 2] = sample(channels[0][frame])
          both[frame * 2 + 1] = sample(channels[right][frame])
        }
        both.withUnsafeBufferPointer { pcm.append($0) }
      } else {
        var mono = [Int16](repeating: 0, count: frames)
        for frame in 0..<frames {
          var sum: Float = 0
          for channel in 0..<count { sum += channels[channel][frame] }
          mono[frame] = sample(sum / Float(count))
        }
        mono.withUnsafeBufferPointer { pcm.append($0) }
      }
    }
    if status == .endOfStream || frames == 0 { break }
  }
  if pcm.isEmpty { throw audioError("no audio decoded") }
  return pcm
}
