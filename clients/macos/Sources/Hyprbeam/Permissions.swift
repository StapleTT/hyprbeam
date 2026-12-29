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

  /// Ask when the app starts, once for each build, so that a no is not questioned every time.
  func askAtLaunch() {
    guard !HostStore.testing, !isTrusted, let build = Self.build, HostStore.defaults.string(forKey: Self.askedKey) != build else { return }
    HostStore.defaults.set(build, forKey: Self.askedKey)
    ask()
  }

  /// Have macOS ask.
  ///
  /// The permission belongs to a signature, which is another one for each build without `SIGN_ID`. The entry of an earlier build does not count
  /// any more, but can look allowed in System Settings and keep macOS from asking, so it goes first.
  func ask() {
    guard !AXIsProcessTrusted(), let id = Bundle.main.bundleIdentifier else { return }
    let reset = Process()
    reset.executableURL = URL(filePath: "/usr/bin/tccutil")
    reset.arguments = ["reset", "Accessibility", id]
    reset.standardOutput = FileHandle.nullDevice
    reset.standardError = FileHandle.nullDevice
    reset.terminationHandler = { _ in DispatchQueue.main.async { Self.prompt() } }
    do { try reset.run() } catch { Self.prompt() }
  }

  /// Keep `isTrusted` current until cancelled.
  func watch() async {
    while !Task.isCancelled {
      let trusted = AXIsProcessTrusted()
      if trusted != isTrusted { isTrusted = trusted }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  private static func prompt() {
    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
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
