import AppKit
import ApplicationServices
import Security

/// The Accessibility permission, without which macOS keeps shortcuts such as Command-Tab for itself.
///
/// macOS asks for the local network by itself when the home page looks for hosts, and for other apps' clipboard when there is something to paste.
@MainActor @Observable
final class Permissions {
  static let shared = Permissions()

  private(set) var isTrusted = AXIsProcessTrusted()
  private static let askedKey = "askedForAccessibility"

  /// Whether the home page should explain the permission and offer to open the settings.
  var isAsking = false

  /// Ask when the app starts, once for each build, so that a no is not questioned every time.
  ///
  /// The permission belongs to a signature, which is another one for each build without `SIGN_ID`. The entry of an earlier build does not count
  /// any more, but can look allowed in System Settings, so it goes first.
  func askAtLaunch() {
    guard !HostStore.testing, !isTrusted, let build = Self.build, HostStore.defaults.string(forKey: Self.askedKey) != build,
      let id = Bundle.main.bundleIdentifier
    else { return }
    HostStore.defaults.set(build, forKey: Self.askedKey)
    let reset = Process()
    reset.executableURL = URL(filePath: "/usr/bin/tccutil")
    reset.arguments = ["reset", "Accessibility", id]
    reset.standardOutput = FileHandle.nullDevice
    reset.standardError = FileHandle.nullDevice
    reset.terminationHandler = { _ in DispatchQueue.main.async { self.isAsking = true } }
    do { try reset.run() } catch { isAsking = true }
  }

  /// Open the place in System Settings where the user can allow it. macOS has a message of its own for that, but often does not show it.
  func openSettings() {
    guard !AXIsProcessTrusted() else { return }
    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)  // may put the app in the list
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
  }

  /// Keep `isTrusted` current until cancelled.
  func watch() async {
    while !Task.isCancelled {
      let trusted = AXIsProcessTrusted()
      if trusted != isTrusted { isTrusted = trusted }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  /// What macOS tells this build from others by.
  private static var build: String? {
    var code: SecCode?
    var file: SecStaticCode?
    var info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
      SecCodeCopySigningInformation(file, [], &info) == errSecSuccess, let hash = (info as? [CFString: Any])?[kSecCodeInfoUnique] as? Data
    else { return nil }
    return hash.map { String(format: "%02x", $0) }.joined()
  }
}
