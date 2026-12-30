import Foundation
import Network
import Observation
import HyprbeamCore

/// Hosts on the home page: the saved ones, and those found on the local network.
@MainActor @Observable
final class HostStore {
  /// Test runs keep their hosts apart from the user's.
  nonisolated static let testing: Bool = {
    #if DEBUG
      ProcessInfo.processInfo.environment["HYPRBEAM_TEST_HOST"] != nil
    #else
      false
    #endif
  }()

  static let shared = HostStore()

  private(set) var hosts: [SavedHost] = [] {
    didSet { Self.defaults.set(try? JSONEncoder().encode(hosts), forKey: "hosts") }
  }
  /// Addresses that answered last time.
  private(set) var online: Set<HostAddress> = []
  /// Whether `online` is known.
  private(set) var isChecked = false
  /// Hosts that were just woken and may still need a moment.
  private(set) var waking: Set<SavedHost.ID> = []
  @ObservationIgnored private var wakes: [SavedHost.ID: Task<Void, Never>] = [:]  // each ends the waking of a host
  private var announced: [FoundHost] = []
  @ObservationIgnored private let browser = HostBrowser()
  /// Where hosts and settings are saved.
  nonisolated(unsafe) static let defaults = testing ? UserDefaults(suiteName: "hyprbeam.test")! : .standard

  /// Hosts found on the network that are not saved.
  var found: [FoundHost] { announced.filter { found in !hosts.contains { found.matches($0.address) } } }

  init() {
    if let data = Self.defaults.data(forKey: "hosts"), let saved = try? JSONDecoder().decode([SavedHost].self, from: data) {
      hosts = saved
    }
    browser.onChange = { [weak self] found in self?.announced = found }
    browser.start()
  }

  /// Save a host after pairing, or update the one it was paired as. Returns nil when the keychain refused the secret.
  func save(_ host: SavedHost, paired result: PairingClient.Result) -> SavedHost? {
    let new = host
    // The user may add an address that is already here.
    var host = hosts.first { $0.id == new.id } ?? hosts.first { $0.address == new.address } ?? new
    if host.id == new.id { (host.name, host.address) = (new.name, new.address) }
    host.fingerprint = result.fingerprint
    guard Keychain.save(result.secret, for: host.id) else { return nil }
    if let index = hosts.firstIndex(where: { $0.id == host.id }) { hosts[index] = host } else { hosts.append(host) }
    return host
  }

  func rename(_ host: SavedHost, to name: String) {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, let index = hosts.firstIndex(where: { $0.id == host.id }) else { return }
    hosts[index].name = name
  }

  /// Change what is saved about a host.
  func update(_ id: SavedHost.ID, _ change: (inout SavedHost) -> Void) {
    guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
    var host = hosts[index]
    change(&host)
    if host != hosts[index] { hosts[index] = host }
  }

  /// Give a host another address. It stays paired, as it still has to show the certificate of the pairing. Returns false when another one has it.
  func setAddress(_ address: HostAddress, for host: SavedHost) -> Bool {
    guard !hosts.contains(where: { $0.id != host.id && $0.address == address }) else { return false }
    update(host.id) { $0.address = address }
    return true
  }

  /// Move a host by one place.
  func move(_ host: SavedHost, earlier: Bool) {
    guard let index = hosts.firstIndex(where: { $0.id == host.id }) else { return }
    let other = earlier ? index - 1 : index + 1
    if hosts.indices.contains(other) { hosts.swapAt(index, other) }
  }

  /// The settings for a stream from a host.
  func settings(for id: SavedHost.ID) -> StreamSettings {
    let usual = StreamSettings(Self.defaults)
    return hosts.first { $0.id == id }.map(usual.with) ?? usual
  }

  /// Turn sound on or off, for the host alone if it has a setting of its own.
  func setSound(_ on: Bool, for id: SavedHost.ID) {
    if hosts.first(where: { $0.id == id })?.sound != nil { update(id) { $0.sound = on } } else { Self.defaults.set(on, forKey: StreamSettings.Key.sound) }
  }

  /// The same for the scaling in percent.
  func setScale(_ percent: Int, for id: SavedHost.ID) {
    if hosts.first(where: { $0.id == id })?.scale != nil { update(id) { $0.scale = percent } } else { Self.defaults.set(percent, forKey: StreamSettings.Key.scale) }
  }

  /// Under which the place of a host's window is saved.
  nonisolated static func windowKey(_ id: SavedHost.ID) -> String { "window.\(id.uuidString)" }
  /// Under which the ID of the host is saved that the app connects to when it starts.
  nonisolated static let launchKey = "launchHost"
  nonisolated static let menuBarKey = "menuBar"

  /// Keep what is needed to wake a host, see `SavedHost.wake`.
  func setWake(_ cards: String, for host: SavedHost) {
    guard let index = hosts.firstIndex(where: { $0.id == host.id }), hosts[index].wake != cards else { return }
    hosts[index].wake = cards
  }

  /// Wake a host. It counts as waking for a minute. Returns false without a network.
  func wake(_ host: SavedHost) -> Bool {
    guard WakeOnLan.send(host.wake) else { return false }
    waking.insert(host.id)
    wakes[host.id]?.cancel()  // or an earlier one would cut this one short
    wakes[host.id] = Task {
      guard (try? await Task.sleep(for: .seconds(60))) != nil else { return }
      waking.remove(host.id)
    }
    return true
  }

  func remove(_ host: SavedHost) {
    Keychain.delete(host.id)
    hosts.removeAll { $0.id == host.id }
    Self.defaults.removeObject(forKey: Self.windowKey(host.id))
    if Self.defaults.string(forKey: Self.launchKey) == host.id.uuidString { Self.defaults.removeObject(forKey: Self.launchKey) }
  }

  /// Keep `online` current until cancelled.
  func watch() async {
    defer { isChecked = false }
    while !Task.isCancelled {
      let addresses = Set(hosts.map(\.address))
      let answered = await withTaskGroup(of: HostAddress?.self) { group in
        for address in addresses { group.addTask { await Self.answers(address) ? address : nil } }
        return await group.reduce(into: Set<HostAddress>()) { if let address = $1 { $0.insert(address) } }
      }
      if online != answered { online = answered }
      if !isChecked { isChecked = true }
      try? await Task.sleep(for: .seconds(4))
    }
  }

  private nonisolated static func answers(_ address: HostAddress) async -> Bool {
    guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: address.port)) else { return false }
    let host = address.host.trimmingCharacters(in: ["[", "]"])
    let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
    let states = AsyncStream<Bool> { stream in
      connection.stateUpdateHandler = { state in
        switch state {
        case .ready: stream.yield(true)
        case .failed, .waiting: stream.yield(false)
        default: return
        }
        stream.finish()
      }
      connection.start(queue: .global(qos: .utility))
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) { stream.finish() }
    }
    defer { connection.cancel() }
    for await answered in states { return answered }
    return false
  }
}

/// Finds the hosts that announce themselves.
///
/// NetService is deprecated, but its replacement does not tell a service's host name, and numeric addresses change.
private final class HostBrowser: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
  var onChange: ([FoundHost]) -> Void = { _ in }
  private let browser = NetServiceBrowser()
  private var services: [NetService] = []

  func start() {
    browser.delegate = self
    browser.searchForServices(ofType: "_hyprbeam._tcp.", inDomain: "local.")
  }

  func netServiceBrowser(_: NetServiceBrowser, didFind service: NetService, moreComing _: Bool) {
    services.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_: NetServiceBrowser, didRemove service: NetService, moreComing _: Bool) {
    services.removeAll { $0 == service }
    report()
  }

  func netServiceDidResolveAddress(_: NetService) { report() }

  private func report() {
    let found = services.compactMap { service -> FoundHost? in
      guard var host = service.hostName, service.port > 0 else { return nil }
      if host.hasSuffix(".") { host.removeLast() }
      return FoundHost(name: service.name, address: HostAddress(host: host, port: service.port), numeric: service.addresses?.compactMap(Self.numeric) ?? [])
    }
    onChange(found.sorted { $0.name < $1.name })
  }

  private static func numeric(_ address: Data) -> String? {
    var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
    let result = address.withUnsafeBytes { bytes in
      getnameinfo(bytes.assumingMemoryBound(to: sockaddr.self).baseAddress, socklen_t(address.count), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST)
    }
    return result == 0 ? String(cString: text) : nil
  }
}
