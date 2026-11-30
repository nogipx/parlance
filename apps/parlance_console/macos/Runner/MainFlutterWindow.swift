import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let paths = FlutterMethodChannel(name: "parlance/paths",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    paths.setMethodCallHandler { call, reply in
      guard call.method == "homeDirectory" else { reply(FlutterMethodNotImplemented); return }
      // HOME inside the sandbox is the app container. Agents use the login
      // user's ~/.parlance directory for MCP credentials and Wi-Fi settings.
      if let record = getpwuid(getuid()), let home = record.pointee.pw_dir {
        reply(String(cString: home))
      } else {
        reply(FlutterError(code: "home_directory", message: "Cannot locate your home directory", details: nil))
      }
    }

    super.awakeFromNib()
  }
}
