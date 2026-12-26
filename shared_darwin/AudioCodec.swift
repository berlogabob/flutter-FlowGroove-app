// The app's audio channel on a Mac and on iOS. One file, in both Runner
// targets (macos/Runner.xcodeproj and ios/Runner.xcodeproj).
import AVFoundation

#if os(macOS)
  import FlutterMacOS
#else
  import Flutter
#endif

/// The part of the Android `com.flowgroove/audio` channel that Apple's
/// systems serve. `decodePcm`: a song file as PCM for the click engine, the
/// analysis and the waveform; the system's decoder reads the app's own AAC
/// and resamples every file to the rate asked for. `toAac`: a song file as
/// the copy the app keeps, ADTS AAC-LC.
func registerAudioChannel(_ messenger: FlutterBinaryMessenger) {
  let channel = FlutterMethodChannel(name: "com.flowgroove/audio", binaryMessenger: messenger)
  channel.setMethodCallHandler { call, result in
    guard call.method == "decodePcm" || call.method == "toAac",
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
        let answer: Any
        if call.method == "decodePcm" {
          let stereo = (arguments["channels"] as? Int ?? 1) == 2
          answer = FlutterStandardTypedData(
            bytes: try decodePcm(path: path, sampleRate: Double(sampleRate), stereo: stereo))
        } else {
          guard let out = arguments["out"] as? String else {
            throw audioError("no file to write to")
          }
          let frames = try toAac(
            path: path, out: out, sampleRate: Double(sampleRate),
            bitrate: arguments["bitrate"] as? Int ?? 160_000,
            padFrames: arguments["padFrames"] as? Int ?? 0)
          answer = ["frames": frames]
        }
        DispatchQueue.main.async { result(answer) }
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
  // More than two channels have no format without a layout: the source's own.
  let format = source.channelLayout.map {
    AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, interleaved: false,
      channelLayout: $0)
  }
  guard
    let target = format
      ?? AVAudioFormat(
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

/// `path` as ADTS AAC-LC at `sampleRate`, in its own one or two channels,
/// with `padFrames` of silence in front of it. Returns the frames written,
/// the silence included. Two channels get `bitrate`, one gets 128 kbps (what
/// the app's recorder makes).
///
/// The silence is the caller's way to make the encoder's lead-in a whole
/// number of frames, which it then drops, so that the copy starts on the
/// same sample as the file it was made from.
private func toAac(path: String, out: String, sampleRate: Double, bitrate: Int, padFrames: Int)
  throws -> Int
{
  let source = try AVAudioFile(forReading: URL(fileURLWithPath: path))
  let channels = min(source.processingFormat.channelCount, 2)
  guard
    let pcm = AVAudioFormat(
      commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: channels,
      interleaved: false),
    let converter = AVAudioConverter(from: source.processingFormat, to: pcm),
    let input = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 16384),
    let output = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: 16384)
  else { throw audioError("cannot convert this audio") }
  let settings: [String: Any] = [
    AVFormatIDKey: kAudioFormatMPEG4AAC,
    AVSampleRateKey: sampleRate,
    AVNumberOfChannelsKey: channels,
    AVEncoderBitRateKey: channels == 2 ? bitrate : 128_000,
  ]

  var written = 0
  var readError: Error?
  // In a scope of its own: the writer hands the encoder's last frames to the
  // file when it is released, and a file read before that is 60 ms short.
  // The `.aac` in the name is what makes it ADTS.
  try {
    let writer = try AVAudioFile(
      forWriting: URL(fileURLWithPath: out), settings: settings,
      commonFormat: .pcmFormatFloat32, interleaved: false)
    if padFrames > 0 {
      guard
        let silence = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(padFrames)),
        let data = silence.floatChannelData
      else { throw audioError("cannot convert this audio") }
      silence.frameLength = AVAudioFrameCount(padFrames)
      for channel in 0..<Int(channels) {
        data[channel].update(repeating: 0, count: padFrames)
      }
      try writer.write(from: silence)
      written += padFrames
    }
    while true {
      var convertError: NSError?
      let status = converter.convert(to: output, error: &convertError) { _, inputStatus in
        if readError != nil || source.framePosition >= source.length {
          inputStatus.pointee = .endOfStream
          return nil
        }
        do {
          try source.read(into: input)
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
      if output.frameLength > 0 {
        try writer.write(from: output)
        written += Int(output.frameLength)
      }
      if status == .endOfStream || output.frameLength == 0 { break }
    }
  }()
  if written <= padFrames { throw audioError("no audio decoded") }
  return written
}
