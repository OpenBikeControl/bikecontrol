import FlutterMacOS
import SafariServices

/// The BikeControl Safari extension ships inside this app (target
/// "BikeControl Safari Extension"). Safari turns it on in its own settings;
/// this channel tells Flutter whether it is on and opens those settings.
enum SafariExtensionChannel {
  static let identifier = "de.jonasbark.swiftcontrol.darwin.SafariExtension"

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "bike_control/safari_extension", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "isEnabled":
        SFSafariExtensionManager.getStateOfSafariExtension(withIdentifier: identifier) { state, error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "state", message: error.localizedDescription, details: nil))
            } else {
              result(state?.isEnabled ?? false)
            }
          }
        }
      case "openSettings":
        SFSafariApplication.showPreferencesForExtension(withIdentifier: identifier) { error in
          DispatchQueue.main.async {
            if let error = error {
              result(FlutterError(code: "open", message: error.localizedDescription, details: nil))
            } else {
              result(nil)
            }
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
