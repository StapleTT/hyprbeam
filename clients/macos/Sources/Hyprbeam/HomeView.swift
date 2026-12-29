import HyprbeamCore
import SwiftUI

/// SwiftUI's property wrapper. Since the macOS 27 SDK, `@State` is a macro instead, which only Xcode can expand and its Command Line
/// Tools cannot.
typealias ViewState = SwiftUI.State

/// Start page: the user's hosts, and the ones on the local network.
struct HomeView: View {
  /// Why a stream did not start or ended by itself.
  private struct Problem {
    var host: SavedHost?
    let title: String
    let text: String
    let remedy: Remedy
  }

  /// What the user can do about a problem.
  private enum Remedy { case none, reconnect, pairAgain }

  private let store = HostStore.shared
  private let launcher = Launcher.shared
  private let permissions = Permissions.shared
  @Environment(\.openWindow) private var openWindow
  @AppStorage(HostStore.launchKey, store: HostStore.defaults) private var launchHost = ""
  @ViewState private var stream: StreamController?
  @ViewState private var connecting: SavedHost.ID?
  @ViewState private var awaited: SavedHost.ID?  // connect to it once it is awake
  @ViewState private var pairing: SavedHost?
  @ViewState private var adding = false
  @ViewState private var problem: Problem?
  @ViewState private var removing: SavedHost?
  @ViewState private var renaming: SavedHost?
  @ViewState private var newName = ""
  @ViewState private var moving: SavedHost?  // to another address
  @ViewState private var newAddress = ""

  var body: some View { asking(page) }

  private var page: some View {
    ScrollView {
      GlassEffectContainer(spacing: 16) {
        VStack(alignment: .leading, spacing: 28) {
          if !permissions.isTrusted, !store.hosts.isEmpty { accessibility }
          if !store.hosts.isEmpty { section("Your Hosts") { ForEach(store.hosts, content: card) } }
          if !store.found.isEmpty { section("On Your Network") { ForEach(store.found, content: card) } }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .overlay { if store.hosts.isEmpty && store.found.isEmpty { empty } }
    .frame(minWidth: 520, minHeight: 360)
    .containerBackground(for: .window) { Sky() }
    .background(HomeWindow.Finder())
    .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
    .toolbar {
      Button("Add Host", systemImage: "plus") { adding = true }
        .keyboardShortcut("n")
        .help("Add a host by its address")
      SettingsLink { Label("Settings", systemImage: "gearshape") }
    }
    .task { await store.watch() }
    .task {
      permissions.askAtLaunch()
      await permissions.watch()
    }
    .task {
      launcher.openHome = { openWindow(id: "home") }
      launcher.connectAtLaunch(store.hosts)
      startTest()
    }
    .onChange(of: requested, initial: true) { if let requested { perform(requested) } }
    .onChange(of: awake?.id) { if let awake { open(awake) } }
  }

  /// The page with its sheets and alerts.
  private func asking(_ page: some View) -> some View {
    changing(page)
      .sheet(isPresented: $adding) {
        AddHostView { address in pairing = SavedHost(name: address.host, address: address) }
      }
      .sheet(item: $pairing) { host in PairView(host: host, store: store, onPaired: paired) }
      .alert(problem?.title ?? "", isPresented: isPresent($problem), presenting: problem) { problem in
        switch problem.remedy {
        case .none: EmptyView()
        case .pairAgain: Button("Pair Again") { pairing = problem.host }
        case .reconnect:
          // The stream may have told how to wake the host, or the user may have changed it since.
          if let host = store.hosts.first(where: { $0.id == problem.host?.id }) {
            // Later, because closing this alert would take a new one with it.
            if canWake(host) { Button("Wake Up") { Task { wake(host, connect: true) } } }
            Button("Reconnect") { Task { open(host) } }
          }
        }
        Button(problem.remedy == .none ? "OK" : "Cancel", role: .cancel) {}
      } message: { Text($0.text) }
      .alert("Remove “\(removing?.name ?? "")”?", isPresented: isPresent($removing), presenting: removing) { host in
        Button("Remove", role: .destructive) { store.remove(host) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in Text("You need a new pairing code to use it from this Mac again.") }
  }

  /// The page with the alerts that change a host.
  private func changing(_ page: some View) -> some View {
    page
      .alert("Send all shortcuts to the host?", isPresented: Binding(get: { permissions.isAsking }, set: { permissions.isAsking = $0 })) {
        Button("Open System Settings") { permissions.openSettings() }
        Button("Not Now", role: .cancel) {}
      } message: {
        Text("macOS keeps shortcuts such as ⌘Tab for itself until you turn on hyprbeam under Accessibility. If it is not in the list, add it with the plus button.")
      }
      .alert("Rename Host", isPresented: isPresent($renaming), presenting: renaming) { host in
        TextField("Name", text: $newName)
        Button("Rename") { store.rename(host, to: newName) }
        Button("Cancel", role: .cancel) {}
      }
      .alert("Change Address", isPresented: isPresent($moving), presenting: moving) { host in
        TextField("Address", text: $newAddress)
        Button("Change") { Task { change(host, to: newAddress) } }
        Button("Cancel", role: .cancel) {}
      } message: { Text("“\($0.name)” stays paired. It has to be the same computer.") }
  }

  private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
    Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
  }

  /// Whether there is no stream and nothing is asked in this window.
  private var isFree: Bool {
    stream == nil && !adding && pairing == nil && problem == nil && removing == nil && renaming == nil && moving == nil && !permissions.isAsking
  }

  /// What a link or a menu asks for, once it can be done.
  private var requested: LaunchLink? { isFree && store.isChecked ? launcher.request : nil }

  private func perform(_ link: LaunchLink) {
    launcher.request = nil
    guard let host = link.find(in: store.hosts) else {
      problem = Problem(title: "“\(link.host)” is not one of your hosts", text: "Pair with it first. Links use the name or the address on this page.", remedy: .none)
      return
    }
    switch link.action {
    case .connect: if canWake(host) { wake(host, connect: true) } else { open(host) }
    case .wake:
      if canWake(host) { wake(host, connect: false) } else if !store.online.contains(host.address) {
        problem = Problem(host: host, title: "“\(host.name)” could not be woken", text: "Connect to it once while it is on, so that this Mac learns how to wake it.", remedy: .none)
      }
    }
  }

  private func change(_ host: SavedHost, to text: String) {
    guard let address = HostAddress(text) else {
      problem = Problem(host: host, title: "That is not an address", text: "It looks like 192.168.0.2 or pc.local.", remedy: .none)
      return
    }
    if !store.setAddress(address, for: host) {
      problem = Problem(host: host, title: "Another host has this address", text: "Remove that one first.", remedy: .none)
    }
  }

  /// The host that was woken to connect to it, once it answers. It waits while something else is asked in this window.
  private var awake: SavedHost? {
    guard isFree else { return nil }
    return store.hosts.first { $0.id == awaited && store.waking.contains($0.id) && store.online.contains($0.address) }
  }

  private func canWake(_ host: SavedHost) -> Bool { !store.online.contains(host.address) && !WakeOnLan.packets(host.wake).isEmpty }

  private func section(_ title: LocalizedStringKey, @ViewBuilder cards: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16)], alignment: .leading, spacing: 16, content: cards)
    }
  }

  private var accessibility: some View {
    HStack(spacing: 12) {
      Image(systemName: "keyboard").font(.title2).foregroundStyle(.secondary)
      VStack(alignment: .leading, spacing: 2) {
        Text("Shortcuts such as ⌘Tab stay on the Mac").font(.headline)
        Text("Turn on hyprbeam under Accessibility to send them to the host. If it is not in the list, add it with the plus button.").font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
      Button("Allow…") { permissions.openSettings() }.buttonStyle(.glass)
    }
    .padding(16)
    .glassEffect(.regular, in: .rect(cornerRadius: 22))
  }

  private var empty: some View {
    ContentUnavailableView {
      Label("No Hosts Yet", systemImage: "desktopcomputer")
    } description: {
      Text("Hosts on your network show up here by themselves. You can also add one by its address.")
    } actions: {
      Button("Add Host") { adding = true }.buttonStyle(.glassProminent).controlSize(.large)
    }
  }

  private func card(_ host: SavedHost) -> some View {
    let online = store.online.contains(host.address)
    let waking = !online && store.waking.contains(host.id)
    let status =
      connecting == host.id
      ? "Connecting…" : host.fingerprint == nil ? "Not paired" : online ? "Online" : waking ? "Waking Up…" : "Offline"
    let last = connecting == host.id || waking ? nil : host.lastConnected.map { "Connected \($0.formatted(.relative(presentation: .named)))" }
    return HostCard(name: host.name, address: host.address.display, status: status, last: last, lit: online, locked: host.fingerprint == nil, busy: connecting == host.id || waking) {
      open(host)
    }
    .overlay(alignment: .topTrailing) {
      if canWake(host), !waking, connecting != host.id {
        Button("Wake Up and Connect", systemImage: "power") { wake(host, connect: true) }
          .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle).help("Wake up this host and connect").padding(12)
      }
    }
    .disabled(stream != nil)
    .contextMenu { menu(host) }
  }

  @ViewBuilder private func menu(_ host: SavedHost) -> some View {
    Button("Connect") { open(host) }.disabled(stream != nil || host.fingerprint == nil)
    if canWake(host) { Button("Wake Up Only") { wake(host, connect: false) }.disabled(stream != nil) }
    Button(host.fingerprint == nil ? "Pair…" : "Pair Again…") { pairing = host }
    Button("Open Dashboard") { if let url = URL(string: "https://\(host.address.authority)/") { NSWorkspace.shared.open(url) } }
    Divider()
    Button("Rename…") {
      newName = host.name
      renaming = host
    }
    Button("Change Address…") {
      newAddress = host.address.display
      moving = host
    }
    Button("Move Earlier") { store.move(host, earlier: true) }.disabled(host.id == store.hosts.first?.id)
    Button("Move Later") { store.move(host, earlier: false) }.disabled(host.id == store.hosts.last?.id)
    Toggle("Connect at Launch", isOn: Binding(get: { launchHost == host.id.uuidString }, set: { launchHost = $0 ? host.id.uuidString : "" }))
    Button("Copy Link") {
      guard let url = LaunchLink.url(.connect, name: host.name) else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }
    Divider()
    own("Display", host, \.mirror, [false, true]) { $0 ? "Mirror monitor" : "Virtual display" }
    own("Window Scaling", host, \.scale, StreamSettings.scales, StreamSettings.scaleName)
    own("Bitrate", host, \.limitMbps, StreamSettings.limits, StreamSettings.limitName)
    own("Fullscreen", host, \.fullscreen, [true, false]) { $0 ? "On" : "Off" }
    own("Sound", host, \.sound, [true, false]) { $0 ? "On" : "Off" }
    Divider()
    Button("Remove…", role: .destructive) { removing = host }
  }

  /// A menu for a setting that a host may have of its own.
  private func own<Value: Hashable>(
    _ title: LocalizedStringKey, _ host: SavedHost, _ key: WritableKeyPath<SavedHost, Value?>, _ values: [Value], _ name: @escaping (Value) -> String
  ) -> some View {
    Picker(title, selection: Binding(get: { host[keyPath: key] }, set: { value in store.update(host.id) { $0[keyPath: key] = value } })) {
      Text("As in Settings").tag(Value?.none)
      ForEach(values, id: \.self) { Text(verbatim: name($0)).tag(Value?.some($0)) }
    }
    .pickerStyle(.menu)
  }

  private func card(_ found: FoundHost) -> some View {
    HostCard(name: found.name, address: found.address.display, status: "Not paired", lit: true, locked: true, busy: false) {
      pairing = SavedHost(name: found.name, address: found.address)
    }
    .disabled(stream != nil)
  }

  private func wake(_ host: SavedHost, connect: Bool) {
    if store.wake(host) {
      if connect { awaited = host.id } else if awaited == host.id { awaited = nil }
      return
    }
    problem = Problem(host: host, title: "“\(host.name)” could not be woken", text: explain(URLError(.notConnectedToInternet)), remedy: .none)
  }

  private func open(_ host: SavedHost) {
    guard stream == nil, StreamController.active == nil else { return }
    awaited = nil
    guard let fingerprint = host.fingerprint, let secret = Keychain.secret(for: host.id) else { return pairing = host }
    connecting = host.id
    stream = StreamController(host: host, fingerprint: fingerprint, secret: secret, store: store,
      onStarted: {
        connecting = nil
        store.update(host.id) { $0.lastConnected = .now }
        HomeWindow.hide()
      },
      onCards: { store.setWake($0, for: host) }
    ) { failure in
      stream = nil
      connecting = nil
      HomeWindow.show()
      problem =
        switch failure {
        case nil: nil
        case .unpaired:
          Problem(host: host, title: "“\(host.name)” doesn't know this Mac", text: "This Mac may have been removed in the host's dashboard.", remedy: .pairAgain)
        case .changed:
          Problem(
            host: host, title: "“\(host.name)” has a different certificate",
            text: "Someone may be intercepting the connection. Pair again only if you reinstalled hyprbeam on the host.", remedy: .pairAgain)
        case .message(let text): Problem(host: host, title: "“\(host.name)” disconnected", text: text, remedy: .reconnect)
        }
    }
  }

  private func paired(_ host: SavedHost) {
    #if DEBUG
      if HostStore.testing { open(host) }
    #endif
  }

  /// Lets a test run pair or connect without clicks.
  private func startTest() {
    #if DEBUG
      guard HostStore.testing, let address = HostAddress(ProcessInfo.processInfo.environment["HYPRBEAM_TEST_HOST"] ?? "") else { return }
      if let known = store.hosts.first(where: { $0.address == address }) { open(known) } else { pairing = SavedHost(name: address.host, address: address) }
    #endif
  }
}

/// One host on the home page.
private struct HostCard: View {
  let name: String
  let address: String
  let status: String
  var last: String?
  let lit: Bool
  let locked: Bool
  let busy: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 14) {
        HStack(alignment: .top) {
          Image(systemName: "desktopcomputer").font(.system(size: 34, weight: .light)).symbolRenderingMode(.hierarchical)
          Spacer()
          if busy { ProgressView().controlSize(.small) } else if locked { Image(systemName: "lock.fill").foregroundStyle(.secondary) }
        }
        VStack(alignment: .leading, spacing: 3) {
          Text(name).font(.title3.weight(.semibold)).lineLimit(1)
          Text(address).font(.callout).opacity(0.75).lineLimit(1).truncationMode(.middle)
        }
        HStack(spacing: 6) {
          Circle().fill(lit ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary)).frame(width: 8, height: 8)
          Text(status).font(.caption).opacity(0.75)
          if let last { Text(last).font(.caption).opacity(0.5).lineLimit(1) }
        }
      }
      .padding(18)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(.rect(cornerRadius: 22))
    }
    .buttonStyle(.plain)
    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(name), \(status)")
    .accessibilityHint(locked ? "Pairs with this host" : "Connects to this host")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction(.default, action)
  }
}

/// Asks for the address of a host that does not show up by itself.
private struct AddHostView: View {
  let onAdd: (HostAddress) -> Void
  @Environment(\.dismiss) private var dismiss
  @ViewState private var text = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Add Host").font(.title2.bold())
      TextField("Address", text: $text, prompt: Text("192.168.0.2 or pc.local")).textFieldStyle(.roundedBorder).controlSize(.large).onSubmit(add)
      HStack {
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
        Button("Continue", action: add).buttonStyle(.glassProminent).keyboardShortcut(.defaultAction).disabled(HostAddress(text) == nil)
      }
      .controlSize(.large)
    }
    .padding(24)
    .frame(width: 380)
  }

  private func add() {
    guard let address = HostAddress(text) else { return }
    dismiss()
    onAdd(address)
  }
}

/// Pairs with a host by the code that it shows.
private struct PairView: View {
  private static let length = 6

  let host: SavedHost
  let store: HostStore
  let onPaired: (SavedHost) -> Void
  @Environment(\.dismiss) private var dismiss
  @FocusState private var focused: Bool
  @ViewState private var client: PairingClient  // remembers the certificate between the two steps
  @ViewState private var code = ""
  @ViewState private var problem: String?
  @ViewState private var shown = false  // the host shows a code
  @ViewState private var busy = false

  init(host: SavedHost, store: HostStore, onPaired: @escaping (SavedHost) -> Void) {
    self.host = host
    self.store = store
    self.onPaired = onPaired
    _client = ViewState(initialValue: PairingClient(address: host.address))
  }

  var body: some View {
    VStack(spacing: 20) {
      Text("Pair with “\(host.name)”").font(.title2.bold()).lineLimit(1)
      if shown {
        Text("Enter the code shown on “\(host.name)”").multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        TextField("Pairing code", text: $code, prompt: Text("000000"))
          .textFieldStyle(.plain).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit().tracking(6).multilineTextAlignment(.center)
          .focused($focused).disabled(busy)
          .frame(width: 210, height: 56).glassEffect(.regular, in: .rect(cornerRadius: 14))
          .onChange(of: code) {
            let digits = String(code.filter { $0.isASCII && $0.isNumber }.prefix(Self.length))
            if digits != code { code = digits } else if digits.count == Self.length { Task { await pair() } }
          }
      }
      if let problem {
        Label(problem, systemImage: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor).fixedSize(horizontal: false, vertical: true)
      } else if !shown {
        ProgressView("Contacting the host…").padding(.vertical, 24)
      }
      HStack {
        Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
        Button("New Code") { Task { await ask() } }.buttonStyle(.glass).disabled(busy)
        if shown {
          Button("Pair") { Task { await pair() } }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
            .disabled(busy || code.count != Self.length)
        }
      }
      .controlSize(.large)
    }
    .padding(28)
    .frame(width: 440)
    .task { await ask() }
  }

  /// Make the host show a code.
  private func ask() async {
    await work {
      code = ""
      try await client.showCode()
      shown = true
      #if DEBUG
        // A test run finds the code in a file, once the host has it.
        if HostStore.testing, let path = ProcessInfo.processInfo.environment["HYPRBEAM_TEST_CODE"] {
          try await Task.sleep(for: .seconds(2))
          code = try String(contentsOfFile: path, encoding: .utf8)
        }
      #endif
    }
    focused = shown
  }

  private func pair() async {
    await work {
      do {
        let result = try await client.pair(code: code)
        var host = host
        if let name = result.name, !name.isEmpty, host.name == host.address.host { host.name = name }
        guard let saved = store.save(host, paired: result) else {
          throw PairingClient.Problem("The Mac's keychain did not save the pairing. Unlock it and try again.")
        }
        dismiss()
        onPaired(saved)
      } catch {
        code = ""
        throw error
      }
    }
    focused = true
  }

  private func work(_ step: () async throws -> Void) async {
    guard !busy else { return }
    busy = true
    problem = nil
    do { try await step() } catch { if !Task.isCancelled { problem = explain(error) } }
    busy = false
  }
}

/// Soft sky behind the glass.
private struct Sky: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let colors: [Color] =
      scheme == .dark
      ? [
        Color(red: 0.04, green: 0.07, blue: 0.18), Color(red: 0.06, green: 0.11, blue: 0.27), Color(red: 0.07, green: 0.10, blue: 0.24),
        Color(red: 0.08, green: 0.17, blue: 0.36), Color(red: 0.12, green: 0.25, blue: 0.46), Color(red: 0.16, green: 0.20, blue: 0.40),
        Color(red: 0.13, green: 0.24, blue: 0.42), Color(red: 0.33, green: 0.27, blue: 0.42), Color(red: 0.42, green: 0.28, blue: 0.34),
      ]
      : [
        Color(red: 0.55, green: 0.76, blue: 0.96), Color(red: 0.63, green: 0.82, blue: 0.98), Color(red: 0.60, green: 0.78, blue: 0.97),
        Color(red: 0.74, green: 0.88, blue: 0.99), Color(red: 0.84, green: 0.93, blue: 1.00), Color(red: 0.82, green: 0.88, blue: 0.98),
        Color(red: 0.92, green: 0.93, blue: 0.97), Color(red: 1.00, green: 0.91, blue: 0.85), Color(red: 1.00, green: 0.86, blue: 0.79),
      ]
    MeshGradient(width: 3, height: 3, points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.6, 0.45], [1, 0.5], [0, 1], [0.5, 1], [1, 1]], colors: colors)
      .ignoresSafeArea()
  }
}
