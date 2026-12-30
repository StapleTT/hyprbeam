import HyprbeamCore
import SwiftUI

/// The settings window.
struct SettingsView: View {
  var body: some View {
    TabView {
      Tab("Stream", systemImage: "display") { StreamPane() }
      Tab("Input", systemImage: "keyboard") { InputPane() }
      Tab("App", systemImage: "gearshape") { AppPane() }
      Tab("Shortcuts", systemImage: "command") { ShortcutsPane() }
    }
    .frame(width: 540)
  }
}

private typealias Key = StreamSettings.Key
private let usual = StreamSettings()

@ViewBuilder private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
  Text(title)
  Text(detail)
}

/// A form as tall as what is in it.
private struct Pane<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    Form { content }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
  }
}

/// A slider for percent.
private struct PercentRow: View {
  let title: LocalizedStringKey
  let detail: LocalizedStringKey
  @Binding var value: Double
  let range: ClosedRange<Double>

  var body: some View {
    LabeledContent {
      HStack {
        Slider(value: $value, in: range) { Text(title) }.labelsHidden().frame(width: 160)
        Text(verbatim: "\(Int(value.rounded())) %").monospacedDigit().frame(width: 48, alignment: .trailing)
      }
    } label: {
      row(title, detail)
    }
  }
}

private struct StreamPane: View {
  @AppStorage(Key.fullscreen, store: HostStore.defaults) private var fullscreen = usual.fullscreen
  @AppStorage(Key.mirror, store: HostStore.defaults) private var mirror = usual.mirror
  @AppStorage(Key.scale, store: HostStore.defaults) private var scale = usual.scale
  @AppStorage(Key.limit, store: HostStore.defaults) private var limit = usual.limitMbps
  @AppStorage(Key.sound, store: HostStore.defaults) private var sound = usual.sound
  @AppStorage(Key.volume, store: HostStore.defaults) private var volume = usual.volume

  var body: some View {
    Pane {
      Section {
        Toggle(isOn: $fullscreen) { row("Auto fullscreen", "Fullscreen has the least delay.") }
        Picker(selection: $mirror) {
          Text("Virtual display").tag(false)
          Text("Mirror monitor").tag(true)
        } label: {
          row("Display", "A virtual display fits this Mac and turns the host's monitors off. Mirroring leaves them on, so anyone in the room can watch.")
        }
        Picker(selection: $scale) {
          ForEach(StreamSettings.scales, id: \.self) { Text(verbatim: StreamSettings.scaleName($0)).tag($0) }
        } label: {
          row("Window scaling", "For a virtual display. Changes at once, also during a stream.")
        }
        .disabled(mirror)
        Picker(selection: $limit) {
          ForEach(StreamSettings.limits, id: \.self) { Text(verbatim: StreamSettings.limitName($0)).tag($0) }
        } label: {
          row("Bitrate", "Auto uses up to 100 Mbps, as long as that adds almost no delay. The others are upper limits.")
        }
        Toggle("Sound", isOn: $sound)
        PercentRow(title: "Volume", detail: "Of the host's sound only. Changes at once, also during a stream.", value: $volume, range: StreamSettings.volumes)
          .disabled(!sound)
      } footer: {
        Text("Control-click a host to give it settings of its own. The display and the bitrate apply from the next connection.")
      }
    }
  }
}

private struct InputPane: View {
  @AppStorage(Key.command, store: HostStore.defaults) private var command = usual.modifiers.command
  @AppStorage(Key.option, store: HostStore.defaults) private var option = usual.modifiers.option
  @AppStorage(Key.control, store: HostStore.defaults) private var control = usual.modifiers.control
  @AppStorage(Key.macShortcuts + ".switcher", store: HostStore.defaults) private var switcher = false
  @AppStorage(Key.macShortcuts + ".spotlight", store: HostStore.defaults) private var spotlight = false
  @AppStorage(Key.macShortcuts + ".screenshots", store: HostStore.defaults) private var screenshots = false
  @AppStorage(Key.macShortcuts + ".spaces", store: HostStore.defaults) private var spaces = false
  @AppStorage(Key.scrollSpeed, store: HostStore.defaults) private var scrollSpeed = usual.scrollSpeed
  @AppStorage(Key.wheelSpeed, store: HostStore.defaults) private var wheelSpeed = usual.wheelSpeed
  @AppStorage(Key.reverseScroll, store: HostStore.defaults) private var reverseScroll = usual.reverseScroll
  @AppStorage(Key.pointerSpeed, store: HostStore.defaults) private var pointerSpeed = usual.pointerSpeed
  @AppStorage(Key.rawPointer, store: HostStore.defaults) private var rawPointer = usual.rawPointer

  var body: some View {
    Pane {
      Section("Modifier keys on the host") {
        modifier("Command ⌘", $command)
        modifier("Option ⌥", $option)
        modifier("Control ⌃", $control)
      }
      Section("Shortcuts that stay on the Mac") {
        Toggle("Switch apps  ⌘⇥", isOn: $switcher)
        Toggle("Spotlight  ⌘Space", isOn: $spotlight)
        Toggle("Screenshots  ⇧⌘3, 4 and 5", isOn: $screenshots)
        Toggle("Mission Control and spaces  ⌃ with an arrow", isOn: $spaces)
      }
      Section("Scrolling") {
        PercentRow(title: "Trackpad speed", detail: "Also for the Magic Mouse.", value: $scrollSpeed, range: StreamSettings.scrollSpeeds)
        PercentRow(title: "Mouse wheel speed", detail: "For mice with a wheel.", value: $wheelSpeed, range: StreamSettings.scrollSpeeds)
        Toggle("Reverse direction", isOn: $reverseScroll)
      }
      Section("Mouse in games") {
        PercentRow(title: "Speed", detail: "While an app on the host holds the pointer.", value: $pointerSpeed, range: StreamSettings.scrollSpeeds)
        Toggle("Without the Mac's acceleration", isOn: $rawPointer)
      }
    }
  }

  private func modifier(_ title: LocalizedStringKey, _ value: Binding<HostModifier>) -> some View {
    Picker(title, selection: value) {
      Text("Super").tag(HostModifier.super)
      Text("Control").tag(HostModifier.control)
      Text("Alt").tag(HostModifier.alt)
    }
  }
}

private struct AppPane: View {
  @AppStorage(Key.clipboard, store: HostStore.defaults) private var clipboard = usual.clipboard
  @AppStorage(Key.keepAwake, store: HostStore.defaults) private var keepAwake = usual.keepAwake
  @AppStorage(Key.screenshotFile, store: HostStore.defaults) private var screenshotFile = usual.screenshotFile
  @AppStorage(Key.warning, store: HostStore.defaults) private var warning = usual.warning
  @AppStorage(Key.statistics, store: HostStore.defaults) private var statistics = usual.statistics
  @AppStorage(HostStore.menuBarKey, store: HostStore.defaults) private var menuBar = false

  var body: some View {
    Pane {
      Toggle("Shared clipboard", isOn: $clipboard)
      Toggle(isOn: $keepAwake) { row("Keep the display on", "While a stream is visible.") }
      Picker("Screenshots", selection: $screenshotFile) {
        Text("Copy to clipboard").tag(false)
        Text("Save on desktop").tag(true)
      }
      Toggle(isOn: $warning) { row("Warn about a slow connection", "A note over the picture while it comes late or the sound drops out.") }
      Toggle(isOn: $statistics) { row("Statistics and info", "Frame rate, bitrate and delay over the picture, from the start of a stream.") }
      Toggle(isOn: $menuBar) { row("Show in menu bar", "Connects from there. hyprbeam then stays open when you close its window.") }
    }
  }
}

private struct ShortcutsPane: View {
  var body: some View {
    Pane {
      Section("During a stream") {
        LabeledContent("Disconnect", value: "⌃⌥⇧Q")
        LabeledContent("Fullscreen or window", value: "⌃⌥⇧F")
        LabeledContent("Small window to watch", value: "⌃⌥⇧P")
        LabeledContent("Larger or smaller", value: "⌃⌥⇧=  ⌃⌥⇧−")
        LabeledContent("Sound on or off", value: "⌃⌥⇧M")
        LabeledContent("Screenshot", value: "⌃⌥⇧C")
        LabeledContent("Show or hide statistics", value: "⌃⌥⇧S")
        LabeledContent("Release or use the keyboard", value: "⌃⌥⇧R")
      }
    }
  }
}
