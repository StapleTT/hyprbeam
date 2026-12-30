import AppKit
import HyprbeamCore

/// Sends the keyboard and mouse to the host while the stream window is in front. Use it from the main thread.
///
/// A local monitor sees ordinary keys. macOS handles shortcuts such as Command-Tab before any app does, so those
/// need an event tap, which only works once the user allows hyprbeam under Accessibility.
final class InputCapture {
  /// Shortcuts that stay on the Mac: Control-Option-Shift with one of these keys.
  enum Shortcut: UInt16 {
    case release = 15  // R
    case fullscreen = 3  // F
    case disconnect = 12  // Q
    case statistics = 1  // S
    case sound = 46  // M
    case small = 35  // P
    case screenshot = 8  // C
    case larger = 24  // =
    case smaller = 27  // -
  }

  private(set) var capturing = false {
    didSet {
      guard capturing != oldValue else { return }
      holdPointer()
      onChange()
    }
  }
  /// An app on the host holds the pointer, as 3D games do. It wants to know how far the mouse goes, not where it is.
  var isWanted = false { didSet { holdPointer() } }
  /// The Mac's pointer is out of sight and stays where it is meanwhile.
  private(set) var isPointerHeld = false
  /// True when system shortcuts reach the host as well.
  var hasSystemKeys: Bool { tap != nil }

  private let send: (String) -> Void
  /// For every shortcut but `release`, which is handled here.
  private let onShortcut: (Shortcut) -> Void
  private let onChange: () -> Void
  private weak var window: NSWindow?
  private var holding: Timer?
  private var state: InputState
  /// A shortcut of the Mac was pressed, which goes on until its modifiers are up.
  private var passing = false
  /// How input works. Whatever is held is let go when that changes.
  var settings: StreamSettings {
    didSet {
      guard settings.modifiers != state.modifiers else { return }
      state.releaseAll().map(send)
      state.modifiers = settings.modifiers
    }
  }
  /// The stream is only watched, so nothing goes to the host.
  var isViewOnly = false { didSet { if isViewOnly { release() } } }
  private var monitor: Any?
  private var tap: CFMachPort?
  private var tapSource: CFRunLoopSource?

  init(
    window: NSWindow, settings: StreamSettings, send: @escaping (String) -> Void, onShortcut: @escaping (Shortcut) -> Void,
    onChange: @escaping () -> Void
  ) {
    self.window = window
    self.settings = settings
    state = InputState(modifiers: settings.modifiers)
    self.send = send
    self.onShortcut = onShortcut
    self.onChange = onChange
    // The host lets go of everything after a second without a word, in case the connection died.
    holding = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
      if let self, self.state.holding { self.send(InputMessage.hold) }
    }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
      guard let self, let copy = event.cgEvent else { return event }
      return self.handle(copy.type, copy) ? nil : event
    }
  }

  func start() {
    guard !isViewOnly else { return }
    passing = false
    capturing = true
  }

  private func holdPointer() {
    let holds = isWanted && capturing
    guard holds != isPointerHeld else { return }
    isPointerHeld = holds
    CGAssociateMouseAndMouseCursorPosition(holds ? 0 : 1)
    if holds { NSCursor.hide() } else { NSCursor.unhide() }
  }

  /// Give the keyboard back to the Mac and let go of everything held on the host.
  func release() {
    capturing = false
    passing = false
    state.releaseAll().map(send)
  }

  func stop() {
    release()
    holding?.invalidate()
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    if let tap {
      CGEvent.tapEnable(tap: tap, enable: false)
      CFMachPortInvalidate(tap)
    }
    if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
    tap = nil
  }

  /// Start the event tap once the user has allowed it. Cheap enough to call every second.
  func enableSystemKeys() {
    guard tap == nil, AXIsProcessTrusted() else { return }
    let mask = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
    let callback: CGEventTapCallBack = { _, type, event, context in
      let capture = Unmanaged<InputCapture>.fromOpaque(context!).takeUnretainedValue()
      if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let tap = capture.tap { CGEvent.tapEnable(tap: tap, enable: true) }
        return Unmanaged.passUnretained(event)
      }
      return capture.handle(type, event) ? nil : Unmanaged.passUnretained(event)
    }
    // `stop()` invalidates the tap before this object goes away.
    guard
      let tap = CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
        callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
    else { return }
    tapSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
    self.tap = tap
    onChange()
  }

  /// Send a key to the host.
  ///
  /// - Returns: True when the Mac must not see the key.
  private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
    guard NSApp.isActive, let window, window.isKeyWindow else { return false }
    let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
    let flags = event.flags
    if passing {
      // The Mac also needs to know when the modifiers are up, as Command-Tab ends with that.
      if type == .flagsChanged, flags.isDisjoint(with: [.maskCommand, .maskShift, .maskControl, .maskAlternate]) { passing = false }
      return false
    }
    if type == .keyDown, flags.isSuperset(of: [.maskControl, .maskAlternate, .maskShift]) {
      let first = event.getIntegerValueField(.keyboardEventAutorepeat) == 0
      if let shortcut = Shortcut(rawValue: code) {
        guard first else { return true }
        if shortcut == .release {
          capturing ? release() : start()
        } else {
          if shortcut == .fullscreen { state.releaseAll().map(send) }
          DispatchQueue.main.async { self.onShortcut(shortcut) }  // disconnecting stops this event tap
        }
        return true
      }
    }
    guard capturing, KeyMap.code(code) != nil else { return false }
    if type == .keyDown, settings.macShortcuts.contains(where: { $0.matches(code, flags) }) {
      state.releaseAll().map(send)
      passing = true
      return false
    }

    if code == KeyMap.capsLock {
      // macOS reports a change of the lock, not a press and a release.
      for down in [true, false] { state.key(code, down: down).map(send) }
    } else if let bit = KeyMap.modifierFlags[code] {
      state.key(code, down: flags.rawValue & bit != 0).map(send)
    } else {
      state.key(code, down: type == .keyDown).map(send)
    }
    return true
  }

  func button(_ button: Int, down: Bool) {
    guard !isViewOnly else { return }
    if down, !capturing { start() }
    state.button(button, down: down).map(send)
  }

  func scroll(_ event: NSEvent) {
    guard !isViewOnly else { return }
    let fingers = event.hasPreciseScrollingDeltas
    let speed = (fingers ? settings.scrollSpeed : settings.wheelSpeed) / (settings.reverseScroll ? -100 : 100)
    state.scroll(right: -event.scrollingDeltaX, down: -event.scrollingDeltaY, fingers: fingers, speed: speed).map(send)
  }
}
