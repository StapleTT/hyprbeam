/// Tells when the connection is bad, from one look per second. It neither comes nor goes with a single bad moment.
public struct ConnectionHealth {
  /// Seconds in a row that change its mind.
  private static let patience = 3
  /// Delay in seconds, beyond what the distance to the host takes.
  private static let most = 0.12
  public private(set) var isBad = false
  private var against = 0

  public init() {}

  /// - Parameters:
  ///   - latency: Usual age of a picture when it was shown, or nil without a new picture.
  ///   - roundTrip: Shortest round trip to the host, whose half is the distance.
  ///   - gaps: Dropouts of the sound.
  public mutating func add(latency: Double?, roundTrip: Double?, gaps: Int) {
    let late = latency.map { $0 - (roundTrip ?? 0) / 2 > Self.most } ?? false
    let bad = late || gaps >= 2
    against = bad == isBad ? 0 : against + 1
    if against >= Self.patience { (isBad, against) = (bad, 0) }
  }
}
