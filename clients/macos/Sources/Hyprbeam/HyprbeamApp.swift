import HyprbeamCore
import SwiftUI

@main
struct HyprbeamApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate

  var body: some Scene {
    Window("hyprbeam", id: "home") { HomeView() }
      .defaultSize(width: 760, height: 500)
      .windowResizability(.contentMinSize)
      .commands {
        CommandMenu("Stream") {
          Button("Sound On or Off") { StreamController.active?.toggleSound() }
            .keyboardShortcut("m", modifiers: [.control, .option, .shift])
          Button("Disconnect") { StreamController.active?.close() }
            .keyboardShortcut("q", modifiers: [.control, .option, .shift])
        }
      }
    Settings { SettingsView() }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  /// The home page comes back after a stream, so the stream's window is not the last one.
  func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { !HomeWindow.isHidden }

  /// Quitting during a stream disconnects first.
  func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
    guard let stream = StreamController.active else { return .terminateNow }
    HomeWindow.window = nil  // or it would flash up at the end of the stream
    stream.close {
      // The main queue may be on hold while AppKit waits for the reply.
      RunLoop.main.perform(inModes: [.common, .modalPanel]) { app.reply(toApplicationShouldTerminate: true) }
      CFRunLoopWakeUp(CFRunLoopGetMain())
    }
    return .terminateLater
  }
}

/// The window of the home page, which is hidden during a stream. It is not closed, because the page looks after the stream.
@MainActor
enum HomeWindow {
  fileprivate(set) static weak var window: NSWindow?
  private(set) static var isHidden = false

  static func hide() {
    isHidden = true
    window?.orderOut(nil)
  }

  static func show() {
    guard isHidden else { return }
    isHidden = false
    window?.makeKeyAndOrderFront(nil)
  }

  /// Tells which window the home page is in, as SwiftUI does not.
  struct Finder: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Marker() }
    func updateNSView(_: NSView, context: Context) {}

    private final class Marker: NSView {
      override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { HomeWindow.window = window }
      }
    }
  }
}
