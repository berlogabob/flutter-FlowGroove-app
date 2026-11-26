import AVFoundation
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerAudioChannel(flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// The part of the Android `com.flowgroove/audio` channel that a Mac needs:
/// `decodePcm`, for the formats the app's own decoder cannot read (AAC).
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
    // Minutes of audio: never on the main thread.
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let pcm = try decodePcm(path: path, sampleRate: Double(sampleRate))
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

/// Whole file as mono 16-bit little-endian PCM at `sampleRate`: every channel
/// averaged into one, resampled by the system's converter.
private func decodePcm(path: String, sampleRate: Double) throws -> Data {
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
      var mono = [Int16](repeating: 0, count: frames)
      for frame in 0..<frames {
        var sum: Float = 0
        for channel in 0..<count { sum += channels[channel][frame] }
        let value = max(-1, min(1, sum / Float(count)))
        mono[frame] = Int16((value * 32767).rounded())
      }
      mono.withUnsafeBufferPointer { pcm.append($0) }
    }
    if status == .endOfStream || frames == 0 { break }
  }
  if pcm.isEmpty { throw audioError("no audio decoded") }
  return pcm
}
