import Foundation

/// A host on the home page.
public struct SavedHost: Codable, Equatable, Identifiable {
  public var id: UUID
  public var name: String
  public var address: HostAddress
  /// Certificate the host had when it was paired, or nil when it is not paired.
  public var fingerprint: String?
  /// Highest video bitrate, or nil for the one in the settings.
  public var limitMbps: Int?
  /// The same for the display, the scaling in percent, fullscreen and sound.
  public var mirror: Bool?
  public var scale: Int?
  public var fullscreen: Bool?
  public var sound: Bool?
  /// When a stream last started.
  public var lastConnected: Date?
  /// Hardware addresses of its network cards for `WakeOnLan`, or nil when it has not told them yet.
  public var wake: String?

  public init(id: UUID = UUID(), name: String, address: HostAddress, fingerprint: String? = nil) {
    self.id = id
    self.name = name
    self.address = address
    self.fingerprint = fingerprint
  }
}

/// What a link such as `hyprbeam://connect/my-pc` asks for. Links can come from any website, so they only reach hosts that are already paired.
public struct LaunchLink: Equatable {
  public static let scheme = "hyprbeam"
  public enum Action: String { case connect, wake }
  public let action: Action
  /// Name, address or ID of a saved host.
  public let host: String

  public init(_ action: Action, _ host: SavedHost) {
    self.action = action
    self.host = host.id.uuidString
  }

  /// Read a link; nil when it is not one.
  public init?(_ url: URL) {
    guard url.scheme?.lowercased() == Self.scheme, let action = Action(rawValue: url.host?.lowercased() ?? "") else { return nil }
    let host = url.path(percentEncoded: false).trimmingCharacters(in: ["/"])
    guard !host.isEmpty else { return nil }
    self.action = action
    self.host = host
  }

  /// A link that people can read, by the name of the host.
  public static func url(_ action: Action, name: String) -> URL? {
    var allowed = CharacterSet.urlPathAllowed
    allowed.remove("/")
    return name.addingPercentEncoding(withAllowedCharacters: allowed).flatMap { URL(string: "\(scheme)://\(action.rawValue)/\($0)") }
  }

  public func find(in hosts: [SavedHost]) -> SavedHost? {
    func same(_ other: String) -> Bool { host.caseInsensitiveCompare(other) == .orderedSame }
    return hosts.first { same($0.id.uuidString) } ?? hosts.first { same($0.name) } ?? hosts.first { same($0.address.display) || same($0.address.host) }
  }
}

/// A host that announces itself on the local network.
public struct FoundHost: Equatable, Identifiable {
  public let name: String
  public let address: HostAddress
  /// Its numeric addresses, to recognize a host saved by one of them.
  public let numeric: [String]

  public init(name: String, address: HostAddress, numeric: [String] = []) {
    self.name = name
    self.address = address
    self.numeric = numeric
  }

  public var id: String { address.authority }

  public func matches(_ other: HostAddress) -> Bool {
    other.port == address.port && ([address.host] + numeric).contains { $0.caseInsensitiveCompare(other.host) == .orderedSame }
  }
}
