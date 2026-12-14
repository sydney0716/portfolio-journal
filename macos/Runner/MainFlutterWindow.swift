import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let standardMinimumSize = NSSize(width: 1180, height: 760)

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let visibleFrame = NSScreen.main?.visibleFrame ?? self.frame
    let targetSize = NSSize(width: 1440, height: 920)
    let windowSize = NSSize(
      width: min(targetSize.width, visibleFrame.width * 0.92),
      height: min(targetSize.height, visibleFrame.height * 0.92))
    let windowFrame = NSRect(
      x: visibleFrame.midX - windowSize.width / 2,
      y: visibleFrame.midY - windowSize.height / 2,
      width: windowSize.width,
      height: windowSize.height)

    self.minSize = NSSize(
      width: min(standardMinimumSize.width, visibleFrame.width * 0.92),
      height: min(standardMinimumSize.height, visibleFrame.height * 0.92))
    self.contentViewController = flutterViewController
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.backgroundColor = NSColor(srgbRed: 17.0 / 255, green: 17.0 / 255,
                                   blue: 19.0 / 255, alpha: 1)
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
