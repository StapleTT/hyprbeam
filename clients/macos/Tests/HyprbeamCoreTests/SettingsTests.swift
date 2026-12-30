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

  func testReadsHowInputWorks() {
    let name = "hyprbeam.test.\(UUID().uuidString)"
    let saved = UserDefaults(suiteName: name)!
    defer { saved.removePersistentDomain(forName: name) }
    saved.set("control", forKey: StreamSettings.Key.command)
    saved.set("nonsense", forKey: StreamSettings.Key.option)
    saved.set(true, forKey: StreamSettings.Key.macShortcuts + ".spotlight")
    saved.set(1.0, forKey: StreamSettings.Key.wheelSpeed)
    let settings = StreamSettings(saved)
    XCTAssertEqual(settings.modifiers, Modifiers(command: .control))
    XCTAssertEqual(settings.macShortcuts, [.spotlight])
    XCTAssertEqual(settings.wheelSpeed, 25)
    XCTAssertEqual(settings.pointerSpeed, 100)
  }

  func testAHostsOwnSettingsComeFirst() {
    var host = SavedHost(name: "pc", address: HostAddress("pc.local")!)
    XCTAssertEqual(StreamSettings().with(host), StreamSettings())
    (host.limitMbps, host.mirror, host.scale, host.fullscreen, host.sound) = (0, true, 150, false, false)
    var settings = StreamSettings()
    settings.limitMbps = 10
    settings = settings.with(host)
    XCTAssertEqual(settings.limitMbps, 0)
    XCTAssertTrue(settings.mirror)
    XCTAssertEqual(settings.scale, 150)
    XCTAssertFalse(settings.fullscreen)
    XCTAssertFalse(settings.sound)
    host.scale = 7
    XCTAssertEqual(StreamSettings().with(host).scale, 0)
  }

  func testStepsThroughTheScales() {
    XCTAssertEqual(StreamSettings.scale(after: 200, larger: true), 250)
    XCTAssertEqual(StreamSettings.scale(after: 160, larger: false), 150)
    XCTAssertEqual(StreamSettings.scale(after: 300, larger: true), 300)
    XCTAssertEqual(StreamSettings.scale(after: 100, larger: false), 100)
  }

  func testLinksFindSavedHosts() throws {
    let host = SavedHost(name: "My PC/2", address: HostAddress("10.0.0.2")!)
    let url = try XCTUnwrap(LaunchLink.url(.connect, name: host.name))
    XCTAssertEqual(url.absoluteString, "hyprbeam://connect/My%20PC%2F2")
    let link = try XCTUnwrap(LaunchLink(url))
    XCTAssertEqual(link.action, .connect)
    XCTAssertEqual(link.find(in: [host]), host)
    XCTAssertEqual(LaunchLink(URL(string: "hyprbeam://wake/my%20pc%2F2")!)?.find(in: [host]), host)
    XCTAssertEqual(LaunchLink(URL(string: "hyprbeam://wake/10.0.0.2")!)?.find(in: [host]), host)
    XCTAssertEqual(LaunchLink(.wake, host).find(in: [host]), host)
    XCTAssertNil(LaunchLink(URL(string: "hyprbeam://connect/other")!)?.find(in: [host]))
    for wrong in ["hyprbeam://connect", "hyprbeam://remove/pc", "https://connect/pc"] { XCTAssertNil(LaunchLink(URL(string: wrong)!)) }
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
