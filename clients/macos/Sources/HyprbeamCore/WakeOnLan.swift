import Darwin
import Foundation

/// Wakes a host that is asleep, with a magic packet for its network card.
public enum WakeOnLan {
  /// One magic packet for each card.
  ///
  /// - Parameter cards: Hardware addresses as the host tells them, with a space between them. Whatever is none is left out.
  public static func packets(_ cards: String?) -> [Data] {
    (cards ?? "").split(separator: " ").compactMap { card in
      let parts = card.split(separator: ":", omittingEmptySubsequences: false)
      let bytes = parts.compactMap { $0.count == 2 ? UInt8($0, radix: 16) : nil }
      guard parts.count == 6, bytes.count == 6 else { return nil }
      return Data(repeating: 0xFF, count: 6) + Data((0..<16).flatMap { _ in bytes })
    }
  }

  /// Send the packets to every network that this Mac is on. Returns whether any could be sent.
  public static func send(_ cards: String?) -> Bool {
    let socket = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
    guard socket >= 0 else { return false }
    defer { close(socket) }
    var on: Int32 = 1
    setsockopt(socket, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))
    var sent = false
    for packet in packets(cards) {
      for var network in networks() {
        let count = packet.withUnsafeBytes { bytes in
          withUnsafePointer(to: &network) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
              sendto(socket, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
          }
        }
        if count == packet.count { sent = true }  // otherwise another network may still work
      }
    }
    return sent
  }

  /// The address in each network that reaches everybody there.
  private static func networks() -> [sockaddr_in] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0, let first else { return [] }
    defer { freeifaddrs(first) }
    return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { pointer in
      let entry = pointer.pointee
      guard entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_BROADCAST) != 0,
        entry.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET), let everybody = entry.ifa_dstaddr
      else { return nil }
      var address = everybody.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
      address.sin_port = in_port_t(9).bigEndian
      return address
    }
  }
}
