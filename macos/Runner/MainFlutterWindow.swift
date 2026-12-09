import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Same first size as Windows (1280×720 content area, a bit taller for the
  /// macOS title bar). Below about 1280 points wide the app's scaler leaves
  /// Home less than 1000 points and it switches to the narrow, phone-like
  /// layout (no locations panel beside the connect button).
  private static let defaultSize = NSSize(width: 1280, height: 760)
  private static let minimumSize = NSSize(width: 960, height: 620)

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    var size = MainFlutterWindow.defaultSize
    if let visible = (self.screen ?? NSScreen.main)?.visibleFrame {
      // Small screens: as large as fits, keeping the window on screen.
      size.width = min(size.width, visible.width - 40)
      size.height = min(size.height, visible.height - 40)
    }
    self.setContentSize(size)
    self.contentMinSize = MainFlutterWindow.minimumSize
    self.center()
    // Remembers the size and position the user chooses (restored on the
    // next launch; the first launch uses the size above).
    self.setFrameAutosaveName("NoiseVPNMainWindow")

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
