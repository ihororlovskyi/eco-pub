import CryptoKit
import EcoFlowKit
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
  static let enabledKey = "enabled"
  static let hiddenKey = "hiddenDevices"
  static let percentageKey = "showsPercentage"
  static let orderKey = "deviceOrder"
  static let closedKey = "closedDevices"
  static let feedNameKey = "feedName"
  static let unreadableKeysMessage = "Couldn’t read the keys from Keychain. Showing sample devices."

  /// Switched off, the app reads no device and sends no command.
  private(set) var isEnabled: Bool
  /// The icon in the menu bar holds the charge, or the EF logo instead of it.
  private(set) var showsPercentage: Bool
  private(set) var devices: [DeviceSnapshot] = []
  /// Fingerprints of the devices left out of the menu. A new device is shown until it is hidden.
  private var hidden: Set<String>
  /// Fingerprints of the devices in the order the user gave them. A new device comes after them.
  private var order: [String]
  /// Fingerprints of the devices closed to the API. Only an answer of a connected device says so.
  private var closed: Set<String>
  private(set) var isDemo: Bool
  private(set) var isLoading = false
  private(set) var lastError: String?
  private(set) var lastUpdated: Date?
  /// Commands not yet confirmed by a read of the device, by outlet. Their switches wait.
  private(set) var pending: [String: PendingCommand] = [:]
  private(set) var hasStoredKeys: Bool
  /// Started with sample devices on purpose: nobody has looked whether keys are stored.
  private var skippedStore: Bool
  private(set) var storedRegion: Region?

  private var api: EcoFlowAPI
  private(set) var refreshFailed = false
  /// Bumped when the account changes or the app is switched on or off, so a late answer is dropped.
  private var generation = 0
  /// Only the answer to the newest refresh is applied; older ones are stale.
  private var latestRefresh = 0
  private var refreshesRunning = 0
  /// Running reads and commands, cancelled together with `generation`.
  private var reads: [Int: Task<[DeviceSnapshot], Error>] = [:]
  private var commands: [String: Task<Void, Error>] = [:]
  private let store: CredentialStore
  private let defaults: UserDefaults
  private let makeClient: (Credentials) -> EcoFlowAPI
  private let settleDelay: Duration?
  private let notifier: Notifier?
  private var watch = PowerWatch()
  private var pollTask: Task<Void, Never>?

  /// Reads the store once: every further read of the Keychain item may prompt the user.
  init(
    store: CredentialStore,
    forceDemo: Bool = false,
    startPolling: Bool = true,
    settleDelay: Duration? = nil,
    defaults: UserDefaults = .standard,
    notifier: Notifier? = nil,
    makeClient: ((Credentials) -> EcoFlowAPI)? = nil
  ) {
    self.store = store
    self.notifier = notifier
    let makeClient = makeClient ?? { OpenAPIClient(credentials: $0, feed: DeviceFeed(clientID: Self.feedName(in: defaults))) }
    self.makeClient = makeClient
    self.settleDelay = settleDelay
    self.defaults = defaults
    isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    showsPercentage = defaults.object(forKey: Self.percentageKey) as? Bool ?? true
    hidden = Set(defaults.stringArray(forKey: Self.hiddenKey) ?? [])
    order = defaults.stringArray(forKey: Self.orderKey) ?? []
    closed = Set(defaults.stringArray(forKey: Self.closedKey) ?? [])
    skippedStore = forceDemo
    let stored = forceDemo ? .none : store.read()
    if case .found(let credentials) = stored {
      api = makeClient(credentials)
      isDemo = false
      hasStoredKeys = true
      storedRegion = credentials.region
    } else {
      api = DemoAPI()
      isDemo = true
      hasStoredKeys = stored == .unreadable
      if stored == .unreadable { lastError = Self.unreadableKeysMessage }
    }
    if startPolling { startPollingLoop() }
  }

  enum Setting: Equatable {
    case outlet(isOn: Bool)
    case chargeLimit(Int)
  }

  struct PendingCommand: Equatable {
    /// What the menu shows until the device is read again.
    var shown: Setting
    /// The first refresh that may contradict it. Older ones do not know about the command.
    var confirmingRefresh = Int.max
  }

  /// The devices the user wants in the menu, without those closed to the API, which only Settings lists.
  /// The others are still read: one of them can be the main device that knows the charge of a STREAM system.
  var visibleDevices: [DeviceSnapshot] { devices.filter { !isHidden($0) && !$0.isClosed } }

  func isHidden(_ device: DeviceSnapshot) -> Bool { hidden.contains(Self.fingerprint(device.sn)) }

  func setHidden(_ isHidden: Bool, sn: String) {
    if isHidden { hidden.insert(Self.fingerprint(sn)) } else { hidden.remove(Self.fingerprint(sn)) }
    defaults.set(hidden.sorted(), forKey: Self.hiddenKey)
  }

  /// Moves a device to a place counted without it, as in the list of Settings and the menu.
  func move(sn: String, to index: Int) {
    guard let from = devices.firstIndex(where: { $0.sn == sn }) else { return }
    let device = devices.remove(at: from)
    devices.insert(device, at: min(max(index, 0), devices.count))
    let shown = devices.map { Self.fingerprint($0.sn) }
    // A device missing now, like one of another account, keeps its place among those behind the others.
    order = shown + order.filter { !shown.contains($0) }
    defaults.set(order, forKey: Self.orderKey)
  }

  /// A closed device that is offline or could not be read must not come back to the menu.
  private func markingClosed(_ snapshots: [DeviceSnapshot]) -> [DeviceSnapshot] {
    let before = closed
    let marked = snapshots.map { snapshot in
      var device = snapshot
      let key = Self.fingerprint(device.sn)
      if device.isClosed {
        closed.insert(key)
      } else if device.online, !device.readFailed {
        closed.remove(key)
      } else if closed.contains(key) {
        device.isUnsupported = true
      }
      return device
    }
    if closed != before { defaults.set(closed.sorted(), forKey: Self.closedKey) }
    return marked
  }

  private func ordered(_ snapshots: [DeviceSnapshot]) -> [DeviceSnapshot] {
    let places = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
    return snapshots.enumerated().map { (places[Self.fingerprint($1.sn)] ?? order.count + $0, $1) }
      .sorted { $0.0 < $1.0 }.map(\.1)
  }

  /// EcoFlow accepts ten names of a listener a day, so this Mac keeps one.
  private static func feedName(in defaults: UserDefaults) -> String {
    if let name = defaults.string(forKey: feedNameKey) { return name }
    let name = "EcoPub-\(UUID().uuidString)"
    defaults.set(name, forKey: feedNameKey)
    return name
  }

  /// Serial numbers are never written to a file.
  static func fingerprint(_ sn: String) -> String {
    SHA256.hash(data: Data(sn.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  /// What the icon in the menu bar shows.
  var indicator: StatusIcon.State {
    guard isEnabled else { return .off }
    if isDemo, !hasStoredKeys, !skippedStore { return .noKey }
    guard let level = menuBarLevel, let battery = lowestBattery else { return .noData(outletOff: hasOutletOff) }
    return .charge(level, isCharging: battery.isCharging, outletOff: hasOutletOff)
  }

  var menuBarLevel: Int? { lowestBattery?.batteryPercent.map { Int($0.rounded()) } }

  /// The connected battery in the menu with the lowest level, or nil when there is no real
  /// reading. Power stations count only when the menu has no STREAM battery open to the API.
  /// Sample data and the readings of a failed refresh never count.
  private var lowestBattery: DeviceSnapshot? {
    guard !isDemo, !refreshFailed else { return nil }
    let visible = visibleDevices
    let streams = visible.filter { $0.kind.isStreamBattery && !$0.isUnsupported }
    let online = (streams.isEmpty ? visible : streams).filter(\.online)
    // A connected battery without a reading may be the lowest one, and an unknown device that could
    // not be read may be such a battery. One closed to the API never has a reading.
    guard !online.contains(where: {
      $0.kind == .other ? $0.readFailed : $0.kind.hasBattery && !$0.isUnsupported && $0.batteryPercent == nil
    }) else { return nil }
    return online.filter { $0.batteryPercent != nil }.min { $0.batteryPercent! < $1.batteryPercent! }
  }

  /// An AC outlet of a connected STREAM battery in the menu is off. The last known state counts
  /// also after a failed refresh: a lost connection must not look like an outlet back on.
  var hasOutletOff: Bool {
    !isDemo && visibleDevices.contains { device in
      device.online && device.kind.isStreamBattery && device.outlets.contains { !$0.isOn }
    }
  }

  func setShowsPercentage(_ shows: Bool) {
    showsPercentage = shows
    defaults.set(shows, forKey: Self.percentageKey)
  }

  func setEnabled(_ enabled: Bool) {
    guard enabled != isEnabled else { return }
    defaults.set(enabled, forKey: Self.enabledKey)
    isEnabled = enabled
    dropReadings()
    if lastError != Self.unreadableKeysMessage { lastError = nil }
    if enabled { Task { await refresh() } }
  }

  func refresh() async {
    guard isEnabled else { return }
    latestRefresh += 1
    let request = latestRefresh
    refreshesRunning += 1
    isLoading = true
    defer {
      refreshesRunning -= 1
      isLoading = refreshesRunning > 0
    }
    // Forgotten or replaced keys must not be used for one more request: a cancelled task
    // makes no further calls, and URLSession sends nothing from it.
    let client = api
    let read = Task { try await client.snapshots() }
    reads[request] = read
    defer { reads[request] = nil }
    do {
      let snapshots = try await read.value
      guard request == latestRefresh else { return }
      devices = ordered(markingClosed(snapshots))
      if !isDemo {
        notifier?.prepare()
        for alert in watch.alerts(for: devices) { notifier?.show(alert) }
      }
      for (key, command) in pending where request < command.confirmingRefresh {
        show(command.shown, key: key)
      }
      lastUpdated = Date()
      refreshFailed = false
      release(confirmedBy: request)
      // Keep the Keychain warning visible while the sample devices stand in.
      if lastError != Self.unreadableKeysMessage { lastError = nil }
    } catch {
      guard request == latestRefresh else { return }
      refreshFailed = true
      lastError = error.localizedDescription
      release(confirmedBy: request)
    }
  }

  /// The account a click belongs to; the command runs a moment after it.
  var account: Int { generation }

  /// `device` and `outlet` are what the user saw. Nothing is sent once that no longer holds.
  func toggle(_ device: DeviceSnapshot, _ outlet: Outlet, account: Int? = nil) async {
    let key = pendingKey(device, outlet)
    let current = generation
    // After a failed read the shown state may be old, so switching from it is not safe.
    guard account ?? current == current, !refreshFailed, pending[key] == nil,
          let now = devices.first(where: { $0.sn == device.sn }), now.online,
          now.outlets.first(where: { $0.id == outlet.id })?.isOn == outlet.isOn else { return }
    let target = !outlet.isOn, client = api
    await send(.outlet(isOn: target), insteadOf: .outlet(isOn: outlet.isOn), key: key, label: "\(device.name) \(outlet.id.title)") {
      try await client.setOutlet(sn: device.sn, kind: device.kind, outlet: outlet.id, on: target)
    }
  }

  /// Like `toggle`: nothing is sent once the limit the user saw no longer holds.
  func setChargeLimit(_ device: DeviceSnapshot, watts: Int, account: Int? = nil) async {
    let key = limitKey(device)
    let current = generation
    guard account ?? current == current, !refreshFailed, pending[key] == nil,
          let seen = device.chargeLimit, seen != watts,
          let now = devices.first(where: { $0.sn == device.sn }), now.online, now.chargeLimit == seen else { return }
    let client = api
    await send(.chargeLimit(watts), insteadOf: .chargeLimit(seen), key: key, label: "\(device.name) charging limit") {
      try await client.setChargeLimit(sn: device.sn, watts: watts)
    }
  }

  private func send(_ target: Setting, insteadOf previous: Setting, key: String, label: String,
                    _ request: @escaping @Sendable () async throws -> Void) async {
    let current = generation
    pending[key] = PendingCommand(shown: target)
    show(target, key: key)

    // A command still waiting for the network must not leave after the app is switched off.
    let command = Task {
      try Task.checkCancellation()
      try await request()
    }
    commands[key] = command
    var failure: String?
    do {
      try await command.value
    } catch {
      failure = "\(label): \(error.localizedDescription)"
    }
    guard current == generation else { return }
    commands[key] = nil
    if let failure {
      // A lost answer does not say whether the device obeyed: show the last known state
      // and keep the control blocked until the device has been read.
      pending[key]?.shown = previous
      show(previous, key: key)
      lastError = failure
    }
    // The cloud reports the new state a moment after the command.
    try? await Task.sleep(for: settleDelay ?? .seconds(isDemo ? 0.2 : 3))
    guard current == generation else { return }
    // Should this refresh fail, the acknowledged state stays on screen.
    if failure == nil { show(target, key: key) }
    pending[key]?.confirmingRefresh = latestRefresh + 1
    await refresh()
    if let failure, current == generation { lastError = failure }
  }

  func isPending(_ device: DeviceSnapshot, _ outlet: Outlet) -> Bool {
    pending[pendingKey(device, outlet)] != nil
  }

  /// The limit that waits for a read of the device.
  func pendingChargeLimit(_ device: DeviceSnapshot) -> Int? {
    guard case .chargeLimit(let watts)? = pending[limitKey(device)]?.shown else { return nil }
    return watts
  }

  /// Returns false when the keys could not be stored; nothing changes then.
  /// The new account is read in the background, so the form never waits for the network.
  @discardableResult
  func saveKeys(accessKey: String, secretKey: String, region: Region) -> Bool {
    let credentials = Credentials(
      accessKey: accessKey.trimmingCharacters(in: .whitespacesAndNewlines),
      secretKey: secretKey.trimmingCharacters(in: .whitespacesAndNewlines),
      region: region
    )
    guard !credentials.accessKey.isEmpty, !credentials.secretKey.isEmpty, store.save(credentials) else {
      return false
    }
    hasStoredKeys = true
    skippedStore = false
    storedRegion = region
    switchAccount(to: makeClient(credentials), demo: false)
    Task { await refresh() }
    return true
  }

  /// Returns false when the keys are still stored; nothing changes then.
  @discardableResult
  func forgetKeys() -> Bool {
    guard store.remove() else { return false }
    hasStoredKeys = false
    skippedStore = false
    storedRegion = nil
    switchAccount(to: DemoAPI(), demo: true)
    Task { await refresh() }
    return true
  }

  private func switchAccount(to client: EcoFlowAPI, demo: Bool) {
    dropReadings()
    watch = PowerWatch()
    api = client
    isDemo = demo
    lastError = nil
  }

  private func dropReadings() {
    generation += 1
    latestRefresh += 1
    for read in reads.values { read.cancel() }
    for command in commands.values { command.cancel() }
    Task { [api] in await api.stop() }
    commands = [:]
    devices = []
    pending = [:]
    lastUpdated = nil
    refreshFailed = false
  }

  private func pendingKey(_ device: DeviceSnapshot, _ outlet: Outlet) -> String {
    "\(device.sn)/\(outlet.id.rawValue)"
  }

  private func release(confirmedBy request: Int) {
    pending = pending.filter { request < $0.value.confirmingRefresh }
  }

  private func limitKey(_ device: DeviceSnapshot) -> String { "\(device.sn)/chargeLimit" }

  /// A charging limit stays as the device last reported it; the menu shows the pending one apart.
  private func show(_ setting: Setting, key: String) {
    guard case .outlet(let isOn) = setting else { return }
    for d in devices.indices {
      for o in devices[d].outlets.indices where pendingKey(devices[d], devices[d].outlets[o]) == key {
        devices[d].outlets[o].isOn = isOn
      }
    }
  }

  private func startPollingLoop() {
    pollTask = Task { [weak self] in
      while !Task.isCancelled {
        await self?.refresh()
        try? await Task.sleep(for: .seconds(60))
      }
    }
  }
}
