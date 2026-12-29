import HyprbeamCore
import SwiftUI

/// The settings window. They apply from the next connection, but sound and volume at once.
struct SettingsView: View {
  private typealias Key = StreamSettings.Key
  private static let usual = StreamSettings()

  @AppStorage(Key.fullscreen, store: HostStore.defaults) private var fullscreen = Self.usual.fullscreen
  @AppStorage(Key.mirror, store: HostStore.defaults) private var mirror = Self.usual.mirror
  @AppStorage(Key.scale, store: HostStore.defaults) private var scale = Self.usual.scale
  @AppStorage(Key.limit, store: HostStore.defaults) private var limit = Self.usual.limitMbps
  @AppStorage(Key.sound, store: HostStore.defaults) private var sound = Self.usual.sound
  @AppStorage(Key.volume, store: HostStore.defaults) private var volume = Self.usual.volume
  @AppStorage(Key.clipboard, store: HostStore.defaults) private var clipboard = Self.usual.clipboard
  @AppStorage(Key.scrollSpeed, store: HostStore.defaults) private var scrollSpeed = Self.usual.scrollSpeed
  @AppStorage(Key.keepAwake, store: HostStore.defaults) private var keepAwake = Self.usual.keepAwake
  @AppStorage(Key.statistics, store: HostStore.defaults) private var statistics = Self.usual.statistics

  var body: some View {
    Form {
      Section {
        Toggle(isOn: $fullscreen) { row("Auto fullscreen", "Fullscreen has the least delay.") }
        Picker(selection: $mirror) {
          Text("Virtual display").tag(false)
          Text("Mirror monitor").tag(true)
        } label: {
          row("Display", "A virtual display fits this Mac and turns the host's monitors off. Mirroring leaves them on, so anyone in the room can watch.")
        }
        Picker(selection: $scale) {
          ForEach(StreamSettings.scales, id: \.self) { Text(verbatim: $0 == 0 ? "Like this Mac" : "\($0) %").tag($0) }
        } label: {
          row("Window scaling", "For a virtual display.")
        }
        .disabled(mirror)
        Picker(selection: $limit) {
          ForEach(StreamSettings.limits, id: \.self) { Text(verbatim: StreamSettings.limitName($0)).tag($0) }
        } label: {
          row("Bitrate", "Auto uses up to 100 Mbps, as long as that adds almost no delay. The others are upper limits. Control-click a host to set another one for that host.")
        }
        Toggle("Sound", isOn: $sound)
        LabeledContent {
          HStack {
            Slider(value: $volume, in: StreamSettings.volumes) { Text("Volume") }.labelsHidden().frame(width: 160)
            Text(verbatim: "\(Int(volume.rounded())) %").monospacedDigit().frame(width: 48, alignment: .trailing)
          }
        } label: {
          row("Volume", "Of the host's sound only. Changes at once, also during a stream.")
        }
        .disabled(!sound)
        Toggle("Shared clipboard", isOn: $clipboard)
        LabeledContent {
          HStack {
            Slider(value: $scrollSpeed, in: StreamSettings.scrollSpeeds) { Text("Trackpad scrolling speed") }.labelsHidden().frame(width: 160)
            Text(verbatim: "\(Int(scrollSpeed.rounded())) %").monospacedDigit().frame(width: 48, alignment: .trailing)
          }
        } label: {
          row("Trackpad scrolling speed", "Does not change the mouse wheel.")
        }
        Toggle(isOn: $keepAwake) { row("Keep the display on", "While a stream is visible.") }
        Toggle(isOn: $statistics) { row("Statistics and info", "Frame rate, bitrate and delay over the picture.") }
      }
      Section("Shortcuts during a stream") {
        LabeledContent("Disconnect", value: "⌃⌥⇧Q")
        LabeledContent("Fullscreen or window", value: "⌃⌥⇧F")
        LabeledContent("Show or hide statistics", value: "⌃⌥⇧S")
        LabeledContent("Sound on or off", value: "⌃⌥⇧M")
        LabeledContent("Release or use the keyboard", value: "⌃⌥⇧R")
      }
    }
    .formStyle(.grouped)
    .frame(width: 520)
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
    Text(title)
    Text(detail)
  }
}
