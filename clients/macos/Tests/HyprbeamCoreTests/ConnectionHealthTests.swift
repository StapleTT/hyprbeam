import XCTest

@testable import HyprbeamCore

final class ConnectionHealthTests: XCTestCase {
  func testNeedsAFewSecondsToChangeItsMind() {
    var health = ConnectionHealth()
    for _ in 0..<2 { health.add(latency: 0.3, roundTrip: 0.01, gaps: 0) }
    health.add(latency: 0.03, roundTrip: 0.01, gaps: 0)
    for _ in 0..<2 { health.add(latency: 0.3, roundTrip: 0.01, gaps: 0) }
    XCTAssertFalse(health.isBad)
    health.add(latency: nil, roundTrip: 0.01, gaps: 2)
    XCTAssertTrue(health.isBad)
    for _ in 0..<3 { health.add(latency: nil, roundTrip: nil, gaps: 0) }
    XCTAssertFalse(health.isBad)
  }

  func testAFarHostIsNotABadConnection() {
    var health = ConnectionHealth()
    for _ in 0..<9 { health.add(latency: 0.18, roundTrip: 0.25, gaps: 0) }
    XCTAssertFalse(health.isBad)
  }
}
