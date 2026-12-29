import Foundation

/// The user's settings. The dashboard in the browser has most of them too. A host may have some of its own, see `SavedHost`.
public struct StreamSettings: Equatable {
  /// Names under which they are saved.
  public enum Key {
    public static let limit = "limitMbps", mirror = "mirror", scale = "scale", fullscreen = "fullscreen", statistics = "statistics", keepAwake = "keepAwake"
    public static let scrollSpeed = "scrollSpeed", sound = "sound", volume = "volume", clipboard = "clipboard"
    public static let wheelSpeed = "wheelSpeed", reverseScroll = "reverseScroll", pointerSpeed = "pointerSpeed", rawPointer = "rawPointer"
    public static let command = "command", option = "option", control = "control", macShortcuts = "macShortcuts"
    public static let warning = "warning", screenshotFile = "screenshotFile"
  }

  /// Highest video bitrates in megabits per second, or 0 to let the host weigh quality against delay. It goes below them when the
  /// network needs it.
  public static let limits = [0, 50, 20, 10, 5, 2]
  public static func limitName(_ mbps: Int) -> String { mbps == 0 ? "Auto" : "\(mbps) Mbps" }
  /// Scaling of windows on a virtual screen in percent, or 0 for that of this Mac.
  public static let scales = [0, 100, 125, 150, 175, 200, 250, 300]
  public static func scaleName(_ percent: Int) -> String { percent == 0 ? "Like this Mac" : "\(percent) %" }
  public static let scrollSpeeds = 25.0...300.0
  public static let volumes = 0.0...100.0

  /// The next larger or smaller scaling in percent, from the one in use.
  public static func scale(after percent: Int, larger: Bool) -> Int {
    let steps = scales.filter { $0 > 0 }
    return (larger ? steps.first { $0 > percent } : steps.last { $0 < percent }) ?? percent
  }

  /// Highest video bitrate for hosts without one of their own.
  public var limitMbps = 0
  /// Whether to show the host's own monitor instead of a virtual display.
  public var mirror = false
  public var scale = 0
  /// Whether streams start in fullscreen.
  public var fullscreen = true
  /// Whether streams start with their statistics on screen.
  public var statistics = false
  /// Whether the display stays on during a stream.
  public var keepAwake = true
  /// Speed of trackpad scrolling in percent.
  public var scrollSpeed = 100.0
  /// Speed of the mouse wheel in percent.
  public var wheelSpeed = 100.0
  /// Whether scrolling goes the other way than on the Mac.
  public var reverseScroll = false
  /// Speed of the mouse in percent, while an app on the host holds the pointer.
  public var pointerSpeed = 100.0
  /// Whether the Mac's acceleration is left out then.
  public var rawPointer = false
  /// What the Mac's modifier keys are on the host.
  public var modifiers = Modifiers()
  /// Shortcuts that stay on the Mac.
  public var macShortcuts: Set<MacShortcut> = []
  /// Whether to tell when the connection is bad.
  public var warning = true
  /// Whether screenshots become a file on the desktop instead of going to the clipboard.
  public var screenshotFile = false
  /// Whether this Mac plays the host's sound.
  public var sound = true
  /// How loud it plays the sound, in percent of the Mac's own volume.
  public var volume = 100.0
  /// Whether copied text goes to the other side.
  public var clipboard = true

  public init() {}

  /// Read what is saved. Values that make no sense become good ones.
  public init(_ saved: UserDefaults) {
    func value<Value>(_ key: String, _ usual: Value) -> Value { saved.object(forKey: key) as? Value ?? usual }
    let limit = value(Key.limit, limitMbps)
    if Self.limits.contains(limit) { limitMbps = limit }
    mirror = value(Key.mirror, mirror)
    let percent = value(Key.scale, scale)
    if Self.scales.contains(percent) { scale = percent }
    fullscreen = value(Key.fullscreen, fullscreen)
    statistics = value(Key.statistics, statistics)
    keepAwake = value(Key.keepAwake, keepAwake)
    func speed(_ key: String) -> Double { min(max(value(key, 100.0), Self.scrollSpeeds.lowerBound), Self.scrollSpeeds.upperBound) }
    (scrollSpeed, wheelSpeed, pointerSpeed) = (speed(Key.scrollSpeed), speed(Key.wheelSpeed), speed(Key.pointerSpeed))
    reverseScroll = value(Key.reverseScroll, reverseScroll)
    rawPointer = value(Key.rawPointer, rawPointer)
    func modifier(_ key: String, _ usual: HostModifier) -> HostModifier { HostModifier(rawValue: value(key, "")) ?? usual }
    modifiers = Modifiers(
      command: modifier(Key.command, modifiers.command), option: modifier(Key.option, modifiers.option), control: modifier(Key.control, modifiers.control))
    macShortcuts = Set(MacShortcut.allCases.filter { value(Key.macShortcuts + "." + $0.rawValue, false) })
    warning = value(Key.warning, warning)
    screenshotFile = value(Key.screenshotFile, screenshotFile)
    sound = value(Key.sound, sound)
    volume = min(max(value(Key.volume, volume), Self.volumes.lowerBound), Self.volumes.upperBound)
    clipboard = value(Key.clipboard, clipboard)
  }

  /// These settings with those that a host has of its own.
  public func with(_ host: SavedHost) -> StreamSettings {
    var settings = self
    settings.limitMbps = host.limitMbps ?? limitMbps
    settings.mirror = host.mirror ?? mirror
    if let scale = host.scale, Self.scales.contains(scale) { settings.scale = scale }
    settings.fullscreen = host.fullscreen ?? fullscreen
    settings.sound = host.sound ?? sound
    return settings
  }
}
