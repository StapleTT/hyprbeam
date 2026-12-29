import XCTest

@testable import HyprbeamCore

final class SettingsTests: XCTestCase {
  func testReadsWhatIsSavedAndIgnoresNonsense() {
    let name = "hyprbeam.test.\(UUID().uuidString)"
    let saved = UserDefaults(suiteName: name)!
    defer { saved.removePersistentDomain(forName: name) }
    XCTAssertEqual(StreamSettings(saved), StreamSettings())
    saved.set(10, forKey: StreamSettings.Key.limit)
    saved.set(150, forKey: StreamSettings.Key.scale)
    saved.set(false, forKey: StreamSettings.Key.sound)
    saved.set(true, forKey: StreamSettings.Key.mirror)
    saved.set(9000.0, forKey: StreamSettings.Key.scrollSpeed)
    saved.set(-5.0, forKey: StreamSettings.Key.volume)
    var expected = StreamSettings()
    (expected.limitMbps, expected.scale, expected.sound, expected.scrollSpeed, expected.mirror) = (10, 150, false, 300, true)
    expected.volume = 0
    XCTAssertEqual(StreamSettings(saved), expected)
    saved.set(7, forKey: StreamSettings.Key.limit)
    saved.set("large", forKey: StreamSettings.Key.scale)
    (expected.limitMbps, expected.scale) = (0, 0)
    XCTAssertEqual(StreamSettings(saved), expected)
  }

  func testHostsWithoutALimitOfTheirOwnStillLoad() throws {
    var host = SavedHost(name: "pc", address: HostAddress("pc.local")!, fingerprint: "ab")
    let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(host)) as! [String: Any]
    XCTAssertNil(json["limitMbps"])
    XCTAssertEqual(try JSONDecoder().decode(SavedHost.self, from: JSONEncoder().encode(host)), host)
    host.limitMbps = 10
    XCTAssertEqual(try JSONDecoder().decode(SavedHost.self, from: JSONEncoder().encode(host)).limitMbps, 10)
  }
}
