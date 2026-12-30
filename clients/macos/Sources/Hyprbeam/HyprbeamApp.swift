import HyprbeamCore
import SwiftUI

@main
struct HyprbeamApp: App {
  @NSApplicationDelegateAdaptor private var delegate: AppDelegate
  @AppStorage(HostStore.menuBarKey, store: HostStore.defaults) private var menuBar = false

  var body: some Scene {
    Window("hyprbeam", id: "home") { HomeView() }
      .defaultSize(width: 760, height: 500)
      .windowResizability(.contentMinSize)
      .commands {
        CommandMenu("Stream") {
          Group {
            Button("Small Window On or Off") { StreamController.active?.toggleSmall() }
              .keyboardShortcut("p", modifiers: [.control, .option, .shift])
            Button("Take Screenshot") { StreamController.active?.takeScreenshot() }
              .keyboardShortcut("c", modifiers: [.control, .option, .shift])
            Button("Larger") { StreamController.active?.changeScale(larger: true) }
            Button("Smaller") { StreamController.active?.changeScale(larger: false) }
            Button("Sound On or Off") { StreamController.active?.toggleSound() }
              .keyboardShortcut("m", modifiers: [.control, .option, .shift])
            Divider()
            Button("Disconnect") { StreamController.active?.close() }
              .keyboardShortcut("q", modifiers: [.control, .option, .shift])
          }
          .disabled(!Launcher.shared.isStreaming)
        }
      }
    Settings { SettingsView() }
    MenuBarExtra("hyprbeam", systemImage: "desktopcomputer", isInserted: $menuBar) { MenuBarMenu() }
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  /// The home page comes back after a stream, so the stream's window is not the last one.
  /// With an item in the menu bar, the app stays for that.
  func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { !HomeWindow.isHidden && !HostStore.defaults.bool(forKey: HostStore.menuBarKey) }

  func application(_: NSApplication, open urls: [URL]) {
    if let link = urls.lazy.compactMap(LaunchLink.init).first { Launcher.shared.perform(link) }
  }

  func applicationDockMenu(_: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    if Launcher.shared.isStreaming {
      menu.addItem(withTitle: "Disconnect", action: #selector(disconnect), keyEquivalent: "").target = self
    } else {
      for host in HostStore.shared.hosts {
        let item = menu.addItem(withTitle: "Connect to \(host.name)", action: #selector(connect), keyEquivalent: "")
        item.target = self
        item.representedObject = LaunchLink(.connect, host)
      }
    }
    return menu
  }

  @objc private func connect(_ item: NSMenuItem) { if let link = item.representedObject as? LaunchLink { Launcher.shared.perform(link) } }

  @objc private func disconnect() { StreamController.active?.close() }

  /// Quitting during a stream disconnects first.
  func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
    guard let stream = StreamController.active else { return .terminateNow }
    HomeWindow.isQuitting = true  // or it would flash up at the end of the stream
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
  fileprivate static var isQuitting = false

  static func hide() {
    isHidden = true
    window?.orderOut(nil)
  }

  static func show() {
    guard isHidden, !isQuitting else { return }
    isHidden = false
    if let window { window.makeKeyAndOrderFront(nil) } else { Launcher.shared.openHome() }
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
