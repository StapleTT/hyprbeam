import AppKit
import ApplicationServices
import HyprbeamCore
import os

/// The window of a stream. Without a title bar, macOS would not give it the keyboard.
private final class StreamWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

/// Runs one stream in its own window. Use it from the main thread. What the connection's queue touches is behind `lock`.
final class StreamController: NSObject, NSWindowDelegate, @unchecked Sendable {
  /// The running stream, if any.
  private(set) static weak var active: StreamController?
  static let log = Logger(subsystem: "io.github.staplett.hyprbeam.client", category: "stream")

  /// Numbers for one second of streaming. Guarded by `lock`.
  private struct Stats {
    var received = 0
    var shownAt: [Double] = []
    var bytes = 0
    var decode: [Double] = []
    var arrival: [Double] = []  // age when received
    var display: [Double] = []  // from decoded to on screen
    var latency: [Double] = []
    var offset: [Double] = []  // from the nearest refresh to the swap; a tear shows this far down the screen
  }

  private let connection: StreamConnection
  private let decoder = VideoDecoder()
  private let audio = AudioPlayer()
  private let clipboard: ClipboardSync
  private let onEnded: (StreamFailure?) -> Void
  private let lock = NSLock()
  private var stats = Stats()
  private var lastShown = 0.0  // main thread only
  private var window: NSWindow?
  private var view: StreamView?
  private var hostCursor = NSCursor.arrow { didSet { view?.cursor = hostCursor } }
  private var input: InputCapture?
  private let store: HostStore
  private let host: SavedHost.ID
  private var settings: StreamSettings
  private var request: StreamRequest
  private var settled: Timer?  // after the window changed its size
  private var showStatistics: Bool
  private var settingsObserver: NSObjectProtocol?
  private var health = ConnectionHealth()
  private var roundTrip: Double?  // guarded by `lock`
  /// Where the window goes back to from being small.
  private var small: (frame: NSRect, fullscreen: Bool)?
  private var changingFullscreen = false
  private var bitrateKbps: UInt32 = 0  // guarded by `lock`
  private let title: String
  private var opened = false
  private var timer: Timer?
  private var seconds = 0
  private var reconnecting = false
  private var finished = false
  private var awake: NSObjectProtocol?  // keeps the display on

  @MainActor init(
    host: SavedHost, fingerprint: String, secret: String, store: HostStore, onStarted: @escaping () -> Void,
    onCards: @escaping (String) -> Void,
    onEnded: @escaping (StreamFailure?) -> Void
  ) {
    let settings = store.settings(for: host.id)
    let place = Self.savedPlace(of: host.id)
    let screen = place?.screen ?? NSScreen.main ?? NSScreen.screens[0]
    let windowSize = place.map { NSWindow.contentRect(forFrameRect: $0.frame, styleMask: Self.style).size } ?? Self.windowSize(on: screen)
    self.settings = settings
    self.store = store
    self.host = host.id
    showStatistics = settings.statistics
    title = host.name
    request = StreamRequest(
      points: settings.fullscreen ? Self.fullscreenSize(of: screen) : windowSize, backingScale: screen.backingScaleFactor,
      scale: Self.scale(settings), hertz: Self.hertz(of: screen), limitMbps: settings.limitMbps, mirror: settings.mirror)
    connection = StreamConnection(address: host.address, fingerprint: fingerprint, secret: secret, request: request)
    clipboard = ClipboardSync(pasteboard: Self.pasteboard) { [connection] in connection.sendClipboard($0) }
    self.onEnded = onEnded
    super.init()
    Self.active = self
    Launcher.shared.isStreaming = true
    connection.onStarted = { [weak self] in
      DispatchQueue.main.async {
        guard let self, !self.finished else { return }
        if self.opened { self.resume() } else { self.show() }
        onStarted()
      }
    }
    connection.onCards = { cards in DispatchQueue.main.async { onCards(cards) } }
    connection.onDropped = { [weak self] in DispatchQueue.main.async { self?.pause() } }
    connection.onEnded = { [weak self] reason in DispatchQueue.main.async { self?.finish(reason) } }
    connection.onFrame = { [weak self] in self?.show($0) ?? true }
    connection.onSound = { [weak self] in self?.audio.play($0) }
    connection.onCursor = { [weak self] state in
      DispatchQueue.main.async {
        self?.hostCursor = cursor(for: state)
        #if DEBUG
          Self.log.notice("cursor \(state, privacy: .public)")
        #endif
      }
    }
    connection.onMouseHeld = { [weak self] held in DispatchQueue.main.async { self?.input?.isWanted = held } }
    connection.onClipboard = { [weak self] text in
      DispatchQueue.main.async { if let self, self.settings.clipboard { self.clipboard.receive(text) } }
    }

    Self.log.notice("asking for \(self.request.screen, privacy: .public)")
    // The window is there before the first frame, which would otherwise be lost.
    DispatchQueue.main.async {
      self.makeWindow(content: windowSize, frame: place?.frame)
      if !self.finished { self.connection.start() }
    }
  }

  /// Scaling the user chose for a virtual screen, or nil for that of this Mac.
  private static func scale(_ settings: StreamSettings) -> Double? { settings.scale == 0 ? nil : Double(settings.scale) / 100 }

  private static let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
  private static let smallest = NSSize(width: 320, height: 200)

  /// Where the window of a host's last stream was, if a screen still shows that place.
  private static func savedPlace(of host: SavedHost.ID) -> (screen: NSScreen, frame: NSRect)? {
    guard let text = HostStore.defaults.string(forKey: HostStore.windowKey(host)) else { return nil }
    let screens = NSScreen.screens
    return WindowPlace.fit(NSRectFromString(text), into: screens.map(\.visibleFrame), smallest: smallest).map { (screens[$0.screen], $0.frame) }
  }

  /// Remember where the window is, unless it is fullscreen or small.
  private func savePlace() {
    guard let window, opened, small == nil, !changingFullscreen, !window.styleMask.contains(.fullScreen) else { return }
    HostStore.defaults.set(NSStringFromRect(window.frame), forKey: HostStore.windowKey(host))
  }

  /// Show the stream's window, or the home page while it still connects.
  @MainActor func bringToFront() {
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    (opened ? window : HomeWindow.window)?.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  /// Pictures per second that a screen can show.
  private static func hertz(of screen: NSScreen?) -> Int {
    guard let hertz = screen?.maximumFramesPerSecond, hertz > 0 else { return 60 }
    return hertz
  }

  /// Disconnect and close the window.
  @MainActor func close(done: @escaping () -> Void = {}) { finish(nil, done: done) }

  /// The connection dropped. The last picture stays up while it is being restored.
  private func pause() {
    guard !finished, opened else { return }
    reconnecting = true
    health = ConnectionHealth()
    view?.showWarning(false)
    input?.release()  // the host let go of everything too
    input?.isWanted = false  // it says so again
    showInputState()
  }

  private func resume() {
    reconnecting = false
    input?.release()  // whatever was pressed meanwhile never reached the host
    if window?.isKeyWindow == true { input?.start() }
    showInputState()
  }

  /// Keep the display on while the picture is in sight: watching the host does not count as using the Mac.
  private func updateAwake() {
    let wanted = settings.keepAwake && window?.occlusionState.contains(.visible) == true
    if wanted, awake == nil {
      awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Showing a stream")
    } else if !wanted, let activity = awake {
      ProcessInfo.processInfo.endActivity(activity)
      awake = nil
    }
  }

  func windowDidChangeOcclusionState(_: Notification) { updateAwake() }

  /// Size of a fullscreen window in points. Beside a notch it starts below the menu bar, which is a little taller than the notch.
  private static func fullscreenSize(of screen: NSScreen) -> CGSize {
    var size = screen.frame.size
    if screen.safeAreaInsets.top > 0 { size.height -= max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY) }
    return size
  }

  /// Size of the inside of a new window in points.
  private static func windowSize(on screen: NSScreen) -> CGSize {
    let whole = fullscreenSize(of: screen)
    return CGSize(width: (whole.width * 0.75).rounded(), height: (whole.height * 0.75).rounded())
  }

  @MainActor private func makeWindow(content size: CGSize, frame: NSRect?) {
    let content = NSRect(origin: .zero, size: size)
    guard let view = StreamView(frame: content) else { return finish(.message("Metal is not available on this Mac.")) }
    let window = StreamWindow(contentRect: content, styleMask: Self.style, backing: .buffered, defer: false)
    window.title = title
    window.contentView = view
    window.contentMinSize = Self.smallest
    window.collectionBehavior = .fullScreenPrimary
    window.isReleasedWhenClosed = false
    window.delegate = self
    let input = InputCapture(
      window: window, settings: settings, send: { [connection] in connection.send($0) }, onShortcut: { [weak self] in self?.perform($0) },
      onChange: { [weak self] in self?.showInputState() })
    view.input = input
    view.cursor = hostCursor
    view.onRestore = { [weak self] in self?.toggleSmall() }
    view.onMouse = { [connection] in connection.send($0) }
    self.input = input
    if let frame { window.setFrame(frame, display: false) } else { window.center() }
    self.window = window
    self.view = view
  }

  @MainActor private func show() {
    guard let window, let view, let input else { return }
    opened = true
    followSettings()
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(view)
    NSApp.activate()
    updateAwake()
    askForSystemKeys()
    input.enableSystemKeys()
    input.start()
    if showStatistics { view.showStatistics("Measuring…") }
    if settings.fullscreen { window.toggleFullScreen(nil) }
    connection.send("key")  // a picture that came before the window was up is gone, and a still screen sends no other
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      self?.report()
      self?.input?.enableSystemKeys()  // starts working as soon as the user allows it
      if self?.window?.isKeyWindow == true, self?.reconnecting == false { self?.checkClipboard() }  // copied on another device, for example
    }
  }

  @MainActor private func perform(_ shortcut: InputCapture.Shortcut) {
    switch shortcut {
    case .release: break  // `InputCapture` does it
    case .fullscreen: toggleFullscreen()
    case .disconnect: close()
    case .sound: toggleSound()
    case .small: toggleSmall()
    case .screenshot: takeScreenshot()
    case .larger: changeScale(larger: true)
    case .smaller: changeScale(larger: false)
    case .statistics:
      showStatistics.toggle()
      if small == nil { view?.showStatistics(showStatistics ? "Measuring…" : nil) }
    }
  }

  /// Turn the sound on or off, here and in the settings.
  @MainActor func toggleSound() { store.setSound(!settings.sound, for: host) }

  /// Make everything on a virtual screen larger or smaller, here and in the settings.
  @MainActor func changeScale(larger: Bool) {
    guard !request.mirror else { return tell("Scaling needs a virtual display") }
    let now = settings.scale > 0 ? settings.scale : Int(((window?.backingScaleFactor ?? 2) * 100).rounded())
    let next = StreamSettings.scale(after: now, larger: larger)
    if next == now { tell("Window scaling \(now) %") } else { store.setScale(next, for: host) }
  }

  /// Follow the settings that can change during a stream. The display and the bitrate cannot.
  @MainActor private func followSettings() {
    settings = store.settings(for: host)
    input?.settings = settings
    audio.volume = settings.volume / 100
    if settings.sound { audio.start() }
    settingsObserver = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: HostStore.defaults, queue: .main) { [weak self] _ in
      DispatchQueue.main.async { self?.settingsChanged() }  // later, as the store may be in the middle of its change
    }
  }

  @MainActor private func settingsChanged() {
    guard !finished else { return }
    let before = settings
    settings = store.settings(for: host)
    guard settings != before else { return }
    input?.settings = settings
    audio.volume = settings.volume / 100
    updateAwake()
    if !settings.warning { view?.showWarning(false) }
    if settings.scale != before.scale, !request.mirror {
      resized()
      tell(settings.scale == 0 ? "Window scaling like this Mac" : "Window scaling \(settings.scale) %")
    }
    if settings.sound != before.sound {
      if settings.sound { audio.start() } else { audio.stop() }
      tell(settings.sound ? "Sound on" : "Sound off   ⌃⌥⇧M turns it on")
    }
  }

  private func checkClipboard() { if settings.clipboard { clipboard.check() } }

  func windowDidResize(_: Notification) { resized() }

  func windowDidChangeBackingProperties(_: Notification) { resized() }

  func windowDidChangeScreen(_: Notification) { resized() }  // which may refresh at another rate

  /// Tell the host once the window keeps its size and screen, as each change takes the host a moment.
  private func resized() {
    guard opened, small == nil else { return }
    settled?.invalidate()
    settled = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
      guard let self, let window = self.window, let view = self.view, !window.isMiniaturized, self.small == nil, !self.changingFullscreen else { return }
      self.request = StreamRequest(
        visit: self.request.visit, points: view.bounds.size, backingScale: window.backingScaleFactor, scale: Self.scale(self.settings),
        hertz: Self.hertz(of: window.screen), limitMbps: self.request.limitMbps, mirror: self.request.mirror)
      self.connection.resize(self.request)
    }
  }

  func windowWillClose(_: Notification) { finish(nil) }

  // MARK: Fullscreen and small

  func windowWillEnterFullScreen(_: Notification) {
    savePlace()
    changingFullscreen = true
  }

  func windowWillExitFullScreen(_: Notification) { changingFullscreen = true }

  func windowDidEnterFullScreen(_: Notification) {
    changingFullscreen = false
    resized()
  }

  func windowDidExitFullScreen(_: Notification) {
    changingFullscreen = false
    if small != nil { shrink() } else { resized() }
  }

  func windowDidFailToEnterFullScreen(_: NSWindow) {
    changingFullscreen = false
    resized()
  }

  func windowDidFailToExitFullScreen(_: NSWindow) {
    changingFullscreen = false
    small = nil
    input?.isViewOnly = false
  }

  private func toggleFullscreen() {
    guard !changingFullscreen else { return }
    if small != nil { toggleSmall() }
    if !changingFullscreen { window?.toggleFullScreen(nil) }  // it may be on its way back there
  }

  /// Turn the window into a small one above all others, only to watch, or back. The host's screen keeps its size meanwhile.
  func toggleSmall() {
    guard opened, !changingFullscreen, let window, let view, let input else { return }
    if let before = small {
      small = nil
      window.level = .normal
      window.collectionBehavior = .fullScreenPrimary
      window.styleMask = Self.style
      window.contentResizeIncrements = NSSize(width: 1, height: 1)  // ends the fixed shape
      window.contentMinSize = Self.smallest
      window.setFrame(before.frame, display: true)
      window.makeFirstResponder(view)
      input.isViewOnly = false
      if window.isKeyWindow, !reconnecting { input.start() }
      window.invalidateCursorRects(for: view)
      if showStatistics { view.showStatistics("Measuring…") }
      showInputState()
      if before.fullscreen { window.toggleFullScreen(nil) } else { resized() }  // the scaling may have changed
      return
    }
    savePlace()
    let fullscreen = window.styleMask.contains(.fullScreen)
    small = (window.frame, fullscreen)
    settled?.invalidate()
    input.isViewOnly = true
    if fullscreen { window.toggleFullScreen(nil) } else { shrink() }  // the first shrinks it once it is out of there
  }

  private func shrink() {
    guard let window, let view, let screen = window.screen ?? NSScreen.main else { return }
    small?.frame = window.frame
    let picture = view.picture.width > 0 ? view.picture : view.bounds.size
    let size = NSSize(width: 480, height: (480 * picture.height / max(1, picture.width)).rounded())
    let area = screen.visibleFrame
    window.styleMask = [.borderless, .resizable]
    window.contentMinSize = NSSize(width: 160, height: 90)
    window.contentAspectRatio = picture
    window.level = .floating
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.setFrame(NSRect(x: area.maxX - size.width - 20, y: area.minY + 20, width: size.width, height: size.height), display: true)
    window.makeFirstResponder(view)
    window.invalidateCursorRects(for: view)
    view.showStatistics(nil)
    view.showWarning(false)
    showInputState()
  }

  // MARK: Screenshot

  /// Copy the picture in its full size, or save it on the desktop.
  func takeScreenshot() {
    guard let image = view?.snapshot() else { return }
    let toFile = settings.screenshotFile
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      DispatchQueue.main.async {
        guard let self, !self.finished else { return }
        guard let png else { return self.tell("The screenshot failed") }
        guard toFile else {
          Self.pasteboard.clearContents()
          return self.tell(Self.pasteboard.setData(png, forType: .png) ? "Screenshot copied" : "The screenshot failed")
        }
        let time = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
        let file = URL.desktopDirectory.appending(path: "hyprbeam \(time).png")
        do {
          try png.write(to: file, options: .withoutOverwriting)
          self.tell("Screenshot saved on the desktop")
        } catch {
          Self.log.error("no screenshot: \(error.localizedDescription, privacy: .public)")
          self.tell("The screenshot could not be saved on the desktop")
        }
      }
    }
  }

  func windowDidBecomeKey(_: Notification) {
    guard !reconnecting else { return }  // `resume()` catches up
    guard opened else { return }
    input?.start()
    checkClipboard()
  }

  /// Test runs get a pasteboard of their own, so they never see or replace what the user copied.
  private static var pasteboard: NSPasteboard {
    #if DEBUG
      if HostStore.testing { return NSPasteboard(name: .init("hyprbeam.test")) }
    #endif
    return .general
  }

  func windowDidResignKey(_: Notification) { input?.release() }

  /// Keep the Mac's menu bar from sliding over the host's own bar at the top edge.
  func window(_: NSWindow, willUseFullScreenPresentationOptions _: NSApplication.PresentationOptions = []) -> NSApplication.PresentationOptions {
    [.fullScreen, .hideMenuBar, .hideDock]
  }

  /// Have macOS explain once per launch that system shortcuts need the Accessibility permission.
  private func askForSystemKeys() {
    #if DEBUG
      if HostStore.testing { return }
    #endif
    _ = Self.askedForSystemKeys
  }

  private static let askedForSystemKeys = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)

  /// Show a short message. Other hints stay up until something changes, so they do not make way for it.
  private func tell(_ text: String) {
    if small != nil || (input?.capturing == true && !reconnecting) { view?.showHint(text, for: 2) } else { showInputState() }
  }

  private func showInputState() {
    guard let input else { return }
    if small != nil {
      window?.title = title
      view?.showHint(reconnecting ? "Reconnecting…" : "Double-click to go back", for: reconnecting ? nil : 4)
      return
    }
    if reconnecting {
      window?.title = "\(title) – reconnecting…"
      view?.showHint("Connection lost. Reconnecting…   ⌃⌥⇧Q disconnect", for: nil)
      return
    }
    let hint = !input.capturing ? "click to control" : input.hasSystemKeys ? "⌃⌥⇧R releases the keyboard" : "⌃⌥⇧R releases the keyboard, system shortcuts stay on the Mac"
    window?.title = "\(title) – \(hint)"
    // The title is out of sight in fullscreen.
    view?.showHint(
      "⌃⌥⇧ with   Q disconnect   F fullscreen   P small window   M \(settings.sound ? "mute" : "unmute")   C screenshot   S statistics   R \(input.capturing ? "release" : "use") keyboard",
      for: input.capturing ? 5 : nil)
  }

  @MainActor private func finish(_ reason: StreamFailure?, done: @escaping () -> Void = {}) {
    guard !finished else { return done() }
    savePlace()
    finished = true
    Self.active = nil
    Launcher.shared.isStreaming = false
    timer?.invalidate()
    timer = nil
    settled?.invalidate()
    if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    settingsObserver = nil
    audio.stop()
    input?.stop()
    input = nil
    window?.delegate = nil
    window?.close()
    window = nil
    updateAwake()
    connection.onEnded = { _ in }
    connection.close(done: done)  // after the releases above are on their way
    onEnded(reason)
  }

  /// Decode and show a frame. Runs on the connection queue. Returns false when a key frame is needed.
  private func show(_ frame: HostMessage) -> Bool {
    guard let view else { return true }
    let begin = CACurrentMediaTime()
    guard let pixels = decoder.decode(frame.payload) else { return false }
    let decoded = CACurrentMediaTime()
    let clock = connection.clock
    lock.withLock {
      bitrateKbps = frame.bitrateKbps
      roundTrip = clock.roundTrip
      stats.received += 1
      stats.bytes += frame.payload.count
      stats.decode.append(decoded - begin)
      if let now = clock.hostTime(at: begin) { stats.arrival.append(now - frame.encoded) }
    }
    view.show(.init(pixels: pixels, captured: frame.isRepeat ? .nan : frame.presented) { [weak self] time in
      guard let self, time > 0 else { return }  // 0 means the picture was never shown
      let age = frame.isRepeat ? nil : clock.hostTime(at: time).map { $0 - frame.presented }
      let offset = self.view?.refreshOffset(of: time)
      self.lock.withLock {
        self.stats.shownAt.append(time)
        self.stats.display.append(time - decoded)
        if let age { self.stats.latency.append(age) }
        if let offset { self.stats.offset.append(offset) }
      }
    })
    return true
  }

  private func report() {
    let (last, limit, roundTrip) = lock.withLock { () -> (Stats, UInt32, Double?) in  // Swift before 6.4 cannot tell by itself
      defer { stats = Stats() }
      return (stats, bitrateKbps, roundTrip)
    }
    func ms(_ values: [Double], _ part: Double) -> String {
      let sorted = values.sorted()
      return sorted.isEmpty ? "–" : String(format: "%.1f", sorted[min(sorted.count - 1, Int(Double(sorted.count) * part))] * 1000)
    }
    let megabits = String(format: "%.1f", Double(last.bytes) * 8 / 1e6)
    let size = view.map { "\(Int($0.convertToBacking($0.bounds).width))x\(Int($0.convertToBacking($0.bounds).height))" } ?? ""
    // Even pacing matters as much as the rate: a picture that stays for two refreshes is a visible hitch.
    let times = ([lastShown] + last.shownAt.sorted()).filter { $0 > 0 }
    lastShown = times.last ?? 0
    let steps = zip(times.dropFirst(), times).map { $0 - $1 }
    let hitches = steps.filter { $0 > 1.5 / Double(request.hertz) }.count
    let line = "\(last.shownAt.count) fps, \(megabits) of \(limit / 1000) Mbps, decode \(ms(last.decode, 0.5)) ms, latency \(ms(last.latency, 0.5)) ms (p95 \(ms(last.latency, 0.95)))"
    let arrival = ms(last.arrival, 0.5)
    let display = ms(last.display, 0.5)
    let offset = "\(ms(last.offset, 0.05)) to \(ms(last.offset, 0.95))"
    let sound = audio.queue.report()
    let picture = view?.picture ?? .zero
    let ages = last.latency.sorted()
    health.add(latency: ages.isEmpty ? nil : ages[ages.count / 2], roundTrip: roundTrip, gaps: settings.sound ? sound.gaps : 0)
    view?.showWarning(settings.warning && health.isBad && small == nil && !reconnecting)
    if showStatistics, small == nil { view?.showStatistics("\(Int(picture.width)) × \(Int(picture.height)), \(line), sound \(sound.bufferedFrames / 48) ms behind") }
    seconds += 1
    if seconds % 5 == 0, last.received > 0 { connection.send("stats \(line)") }  // for whoever looks at the host
    let heard = "audio delay \(sound.bufferedFrames / 48) of \(sound.targetFrames / 48) ms, \(sound.gaps) gaps, \(sound.skips) skips"
    connection.queue.async { [connection] in
      let trip = connection.clock.roundTrip.map { String(format: "%.1f", $0 * 1000) } ?? "–"
      Self.log.notice("\(line, privacy: .public), received \(last.received), \(hitches) hitches, longest \(ms(steps, 1), privacy: .public) ms, arrival \(arrival, privacy: .public) ms, display \(display, privacy: .public) ms, off refresh \(offset, privacy: .public) ms, round trip \(trip, privacy: .public) ms, view \(size, privacy: .public), \(heard, privacy: .public)")
    }
  }
}
