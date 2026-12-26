// The app's audio output channel on a Mac and on iOS. One file, in both Runner
// targets (macos/Runner.xcodeproj and ios/Runner.xcodeproj).
import Foundation

#if os(macOS)
  import CoreAudio
  import FlutterMacOS
#else
  import AVFoundation
  import Flutter
#endif

/// The channel of Android's `AudioRouteEmitter`: the output that plays now and
/// each one after it, as `route` ("speaker", "wired" or "bluetooth", which
/// stands for every wireless one) and `name`. The speaker has no name.
func registerAudioRouteChannel(_ messenger: FlutterBinaryMessenger) {
  FlutterEventChannel(name: "com.flowgroove/audio_route", binaryMessenger: messenger)
    .setStreamHandler(AudioRouteEmitter())
}

private func output(_ route: String, _ name: String) -> [String: String] {
  ["route": route, "name": route == "speaker" ? "" : name]
}

#if os(macOS)
  /// The default output device of the system, and which of its sockets plays.
  private final class AudioRouteEmitter: NSObject, FlutterStreamHandler {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private var events: FlutterEventSink?
    private var device = AudioObjectID(kAudioObjectUnknown)
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
      self?.emit()
    }

    func onListen(withArguments arguments: Any?, eventSink: @escaping FlutterEventSink)
      -> FlutterError?
    {
      events = eventSink
      var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
      AudioObjectAddPropertyListenerBlock(Self.system, &address, .main, changed)
      emit()
      return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
      events = nil
      var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
      AudioObjectRemovePropertyListenerBlock(Self.system, &address, .main, changed)
      watch(AudioObjectID(kAudioObjectUnknown))
      return nil
    }

    private func emit() {
      guard let events = events else { return }
      let current: AudioObjectID =
        Self.number(Self.system, Self.address(kAudioHardwarePropertyDefaultOutputDevice))
        ?? AudioObjectID(kAudioObjectUnknown)
      if current != device { watch(current) }
      events(Self.describe(current))
    }

    /// On an older Mac the jack is a socket of the built-in device, so plugging
    /// it in changes the device's source and not the default device.
    private func watch(_ next: AudioObjectID) {
      var address = Self.address(
        kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
      if device != kAudioObjectUnknown {
        AudioObjectRemovePropertyListenerBlock(device, &address, .main, changed)
      }
      device = next
      if device != kAudioObjectUnknown, AudioObjectHasProperty(device, &address) {
        AudioObjectAddPropertyListenerBlock(device, &address, .main, changed)
      }
    }

    private static func describe(_ device: AudioObjectID) -> [String: String] {
      guard device != kAudioObjectUnknown,
        let transport = number(device, address(kAudioDevicePropertyTransportType))
      else { return output("speaker", "") }
      switch transport {
      case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
        kAudioDeviceTransportTypeAirPlay:
        return output("bluetooth", name(device))
      case kAudioDeviceTransportTypeBuiltIn:
        let source = number(
          device,
          address(kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput))
        // 'hdpn', the headphones on the jack.
        return output(source == 0x6864_706E ? "wired" : "speaker", name(device))
      default:
        return output("wired", name(device))
      }
    }

    private static func address(
      _ selector: AudioObjectPropertySelector,
      scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> AudioObjectPropertyAddress {
      // Element 0 is the main one; its name changed with macOS 12.
      AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
    }

    private static func number(_ object: AudioObjectID, _ property: AudioObjectPropertyAddress)
      -> UInt32?
    {
      var address = property
      var value: UInt32 = 0
      var size = UInt32(MemoryLayout<UInt32>.size)
      guard AudioObjectHasProperty(object, &address),
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
      else { return nil }
      return value
    }

    private static func name(_ device: AudioObjectID) -> String {
      var address = Self.address(kAudioObjectPropertyName)
      var value: Unmanaged<CFString>?
      var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
      else { return "" }
      return value.map { $0.takeRetainedValue() as String } ?? ""
    }
  }
#else
  /// The current route of the app's audio session.
  private final class AudioRouteEmitter: NSObject, FlutterStreamHandler {
    private var observer: NSObjectProtocol?

    func onListen(withArguments arguments: Any?, eventSink: @escaping FlutterEventSink)
      -> FlutterError?
    {
      // The system posts it on a thread of its own.
      observer = NotificationCenter.default.addObserver(
        forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
      ) { _ in eventSink(Self.current()) }
      eventSink(Self.current())
      return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
      observer.map(NotificationCenter.default.removeObserver)
      observer = nil
      return nil
    }

    private static func current() -> [String: String] {
      guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first
      else { return output("speaker", "") }
      switch port.portType {
      case .builtInSpeaker, .builtInReceiver:
        return output("speaker", "")
      case .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .airPlay:
        return output("bluetooth", port.portName)
      default:
        return output("wired", port.portName)
      }
    }
  }
#endif
