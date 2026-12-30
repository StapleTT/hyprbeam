import XCTest

@testable import HyprbeamCore

final class WindowPlaceTests: XCTestCase {
  private let screens = [CGRect(x: 0, y: 0, width: 1470, height: 900), CGRect(x: 1470, y: 0, width: 2560, height: 1400)]
  private let smallest = CGSize(width: 320, height: 200)

  func testStaysWhereItWas() throws {
    let frame = CGRect(x: 1600, y: 100, width: 1000, height: 700)
    let place = try XCTUnwrap(WindowPlace.fit(frame, into: screens, smallest: smallest))
    XCTAssertEqual(place.screen, 1)
    XCTAssertEqual(place.frame, frame)
  }

  func testMovesIntoTheScreen() {
    let place = WindowPlace.fit(CGRect(x: -100, y: 300, width: 1000, height: 1000), into: screens, smallest: smallest)
    XCTAssertEqual(place?.frame, CGRect(x: 0, y: 0, width: 1000, height: 900))
  }

  func testForgetsAScreenThatIsGone() {
    XCTAssertNil(WindowPlace.fit(CGRect(x: 1600, y: 100, width: 1000, height: 700), into: [screens[0]], smallest: smallest))
    XCTAssertNil(WindowPlace.fit(.zero, into: screens, smallest: smallest))
    XCTAssertNil(WindowPlace.fit(CGRect(x: 0, y: 0, width: 500, height: 500), into: [], smallest: smallest))
  }
}
