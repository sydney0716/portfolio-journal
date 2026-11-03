import Cocoa
import FlutterMacOS
import XCTest

class RunnerTests: XCTestCase {

  func testApplicationHasExpectedIdentityAndNativeWindow() {
    XCTAssertEqual(Bundle.main.bundleIdentifier, "com.portfoliojournal.app")
    XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSMainNibFile") as? String, "MainMenu")
    XCTAssertTrue(NSApplication.shared.delegate is FlutterAppDelegate)
    XCTAssertFalse(NSApplication.shared.windows.isEmpty)
  }

}
