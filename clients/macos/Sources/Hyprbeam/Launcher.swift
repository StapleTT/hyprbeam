import AppKit
import HyprbeamCore
import SwiftUI

/// Starts streams from outside the home page: from links, the menu bar and the Dock. The home page does the work.
@MainActor @Observable
final class Launcher {
  static let shared = Launcher()

  /// What the home page should do as soon as it can.
  var request: LaunchLink?
  /// Whether there is a stream, or one is being connected.
  var isStreaming = false
  /// Opens the home page after it was closed. The page itself sets it.
  @ObservationIgnored var openHome: () -> Void = {}
  @ObservationIgnored private var started = false

  func perform(_ link: LaunchLink) {
    if let stream = StreamController.active { return stream.bringToFront() }
    request = link
    openHome()
    NSApp.activate()
  }

  /// Connect to the host the user chose for that, once per launch. Holding Option leaves it out.
  func connectAtLaunch(_ hosts: [SavedHost]) {
    guard !started else { return }
    started = true
    guard request == nil, !HostStore.testing, !NSEvent.modifierFlags.contains(.option), let id = HostStore.defaults.string(forKey: HostStore.launchKey),
      let host = hosts.first(where: { $0.id.uuidString == id && $0.fingerprint != nil })
    else { return }
    request = LaunchLink(.connect, host)
  }
}

/// The menu of the item in the menu bar.
struct MenuBarMenu: View {
  private let store = HostStore.shared
  private let launcher = Launcher.shared

  var body: some View {
    if launcher.isStreaming {
      Button("Show Stream") { StreamController.active?.bringToFront() }
      Button("Disconnect") { StreamController.active?.close() }
    } else {
      ForEach(store.hosts) { host in Button("Connect to \(host.name)") { launcher.perform(LaunchLink(.connect, host)) } }
      Divider()
      Button("Open hyprbeam") {
        launcher.openHome()
        NSApp.activate()
      }
    }
    Divider()
    SettingsLink { Text("Settings…") }
    Button("Quit hyprbeam") { NSApp.terminate(nil) }
  }
}
