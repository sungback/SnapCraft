import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // 캡처 직전 `windowManager.hide()`로 창을 숨기거나 트레이 상주 모드로 전환해도
  // macOS가 앱을 강제 종료하지 않도록 반드시 false를 반환해야 합니다.
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
