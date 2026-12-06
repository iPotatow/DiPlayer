import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var playerHost: MacPlayer?
  private var serviceHost: MacServices?
  private var sourceHost: MacLxSource?

  override func awakeFromNib() {
    let controller = FlutterViewController()
    let windowFrame = frame
    contentViewController = controller
    setFrame(windowFrame, display: true)
    contentMinSize = NSSize(width: 900, height: 506)
    contentAspectRatio = NSSize(width: 16, height: 9)
    if let screen = self.screen ?? NSScreen.main {
      let width = min(1280, screen.visibleFrame.width * 0.95, screen.visibleFrame.height * 16 / 9 * 0.88)
      setContentSize(NSSize(width: width, height: width * 9 / 16))
      center()
    }

    RegisterGeneratedPlugins(registry: controller)
    let messenger = controller.engine.binaryMessenger
    let player = MacPlayer(messenger, window: self)
    playerHost = player
    serviceHost = MacServices(messenger, window: self, player: player)
    sourceHost = MacLxSource(messenger)
    super.awakeFromNib()
  }
}
