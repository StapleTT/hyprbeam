import XCTest

@testable import HyprbeamCore

final class WakeOnLanTests: XCTestCase {
  func testMakesAPacketForEachCard() {
    let packets = WakeOnLan.packets("02:00:00:00:00:0a nonsense 02:00:00:00:00 02:00:00:00:00:00:00:01 02:00:00:00:00:0b")
    XCTAssertEqual(packets.map(\.count), [102, 102])
    XCTAssertEqual(packets.first?.prefix(14), Data([255, 255, 255, 255, 255, 255, 2, 0, 0, 0, 0, 10, 2, 0]))
    XCTAssertEqual(packets.last?.suffix(6), Data([2, 0, 0, 0, 0, 11]))
    for nothing in [nil, "", " "] { XCTAssertEqual(WakeOnLan.packets(nothing), []) }
  }
}
