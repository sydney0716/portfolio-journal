import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private let standardMinimumSize = NSSize(width: 1180, height: 760)
  private let compactMinimumSize = NSSize(width: 390, height: 760)
  private let compactWindowSize = NSSize(width: 430, height: 860)
  private var expandedFrame: NSRect?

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

    self.minSize = standardMinimumSize
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerWindowChannel(flutterViewController: flutterViewController)

    super.awakeFromNib()
  }

  private func registerWindowChannel(flutterViewController: FlutterViewController) {
    let channel = FlutterMethodChannel(
      name: "portfolio_journal/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }

      switch call.method {
      case "setCompactPreview":
        let arguments = call.arguments as? [String: Any]
        let enabled = arguments?["enabled"] as? Bool ?? false
        self.setCompactPreview(enabled)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func setCompactPreview(_ enabled: Bool) {
    if enabled {
      if expandedFrame == nil {
        expandedFrame = frame
      }
      minSize = compactMinimumSize
      setCenteredFrame(size: compactWindowSize)
      return
    }

    minSize = standardMinimumSize
    if let expandedFrame {
      setFrame(frameClampedToVisibleScreen(expandedFrame), display: true, animate: true)
      self.expandedFrame = nil
    } else {
      setCenteredFrame(size: standardMinimumSize)
    }
  }

  private func setCenteredFrame(size: NSSize) {
    let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? frame
    let windowSize = NSSize(
      width: min(size.width, visibleFrame.width * 0.92),
      height: min(size.height, visibleFrame.height * 0.92))
    let windowFrame = NSRect(
      x: visibleFrame.midX - windowSize.width / 2,
      y: visibleFrame.midY - windowSize.height / 2,
      width: windowSize.width,
      height: windowSize.height)
    setFrame(windowFrame, display: true, animate: true)
  }

  private func frameClampedToVisibleScreen(_ sourceFrame: NSRect) -> NSRect {
    let visibleFrame = screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? sourceFrame
    let width = min(sourceFrame.width, visibleFrame.width * 0.92)
    let height = min(sourceFrame.height, visibleFrame.height * 0.92)
    return NSRect(
      x: visibleFrame.midX - width / 2,
      y: visibleFrame.midY - height / 2,
      width: width,
      height: height)
  }
}
