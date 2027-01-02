import AppKit
import EcoFlowKit
import Foundation
@testable import efbr

/// Keys in memory. Tests never touch the Keychain.
final class MemoryStore: CredentialStore {
  var stored: StoredCredentials
  var saves = true
  private(set) var reads = 0

  init(_ stored: StoredCredentials = .none) { self.stored = stored }

  func read() -> StoredCredentials {
    reads += 1
    return stored
  }

  func save(_ credentials: Credentials) -> Bool {
    if saves { stored = .found(credentials) }
    return saves
  }

  var deletes = true

  func remove() -> Bool {
    if deletes { stored = .none }
    return deletes
  }
}

/// A scripted EcoFlow account. Nothing leaves the Mac.
actor MockAPI: EcoFlowAPI {
  private var levels: [(Double, Bool)]
  private var failure: EcoFlowError?
  private(set) var commands: [String] = []

  init(levels: [(Double, Bool)] = [(76, true), (51, true), (18, false)]) { self.levels = levels }

  private var unreadable: Set<String> = []

  func failQuotas(_ sn: String) { unreadable.insert(sn) }

  private var silent: Set<String> = []

  func omitLevel(_ sn: String) { silent.insert(sn) }

  func fail(_ error: EcoFlowError?) { failure = error }

  private var losesAnswer = false
  private var relayOn = true

  private var main: String?

  func setMain(_ sn: String) { main = sn }

  private var refused: Set<String> = []

  func refuse(_ sn: String) { refused.insert(sn) }

  private var microinverter = false

  /// Adds a connected STREAM Microinverter, which has no charge.
  func addMicroinverter() { microinverter = true }

  private var stations: [(sn: String, level: Double, product: String?)] = []

  /// Adds a connected power station with a charge of its own: R331MOCK0, then R331MOCK1.
  func addStation(_ level: Double, product: String? = "DELTA 2") {
    stations.append(("R331MOCK\(stations.count)", level, product))
  }

  func setStation(_ index: Int, _ level: Double) { stations[index].level = level }

  private var power: [String: (grid: Double, load: Double)] = [:]

  /// What the main device says about the power of its system.
  func setPower(_ sn: String, grid: Double, load: Double) { power[sn] = (grid, load) }

  private var chargeLimit = 1200

  func setChargeLimit(sn: String, watts: Int) async throws {
    if let failure { throw failure }
    commands.append("\(sn) limit \(watts)")
    if !ignoresLimits { chargeLimit = watts }
    failure = failureAfterLimit
  }

  private var ignoresLimits = false, failureAfterLimit: EcoFlowError?

  /// Accepts the command, but the device keeps its limit.
  func ignoreLimits() { ignoresLimits = true }

  /// Accepts the command, and every later request fails.
  func failAfterLimit(_ error: EcoFlowError) { failureAfterLimit = error }

  private var deviceName: String?

  func rename(_ name: String) { deviceName = name }

  func setRelay(_ on: Bool) { relayOn = on }

  /// The next command reaches the device, but its answer is lost.
  func loseNextAnswer() { losesAnswer = true }

  func devices() async throws -> [DeviceListItem] {
    if let failure { throw failure }
    return levels.indices.map { DeviceListItem(sn: "BK11MOCK\($0)", name: deviceName ?? "STREAM \($0)", online: levels[$0].1) }
      + (microinverter ? [DeviceListItem(sn: "BK01MOCK", name: "Microinverter", online: true)] : [])
      + stations.map { DeviceListItem(sn: $0.sn, name: "Garage", online: true, productName: $0.product) }
  }

  private var reported: [String: [String: JSONValue]] = [:]
  private(set) var stops = 0

  /// What a battery sends on its own.
  func report(_ sn: String, _ values: [String: JSONValue]) { reported[sn, default: [:]].merge(values) { $1 } }

  func reports(of serials: [String]) async -> [String: [String: JSONValue]] { reported.filter { serials.contains($0.key) } }

  func stop() async { stops += 1 }

  func setOnline(_ index: Int, _ isOnline: Bool) { levels[index].1 = isOnline }

  /// Every battery is a system of its own unless a main device is set.
  func mainSerial(sn: String) async throws -> String { main ?? sn }

  func allQuotas(sn: String) async throws -> [String: JSONValue] {
    if unreadable.contains(sn) { throw EcoFlowError.http(500) }
    if refused.contains(sn) { throw EcoFlowError.api(code: "1006", message: "") }
    if sn.hasPrefix("BK01") { return ["powGetPvSum": .number(300)] }
    if let station = stations.first(where: { $0.sn == sn }) {
      return ["pd.soc": .number(station.level), "pd.wattsOutSum": .number(92), "mppt.cfgChgWatts": .number(Double(chargeLimit))]
    }
    let level = levels[Int(String(sn.last!))!].0
    var quotas: [String: JSONValue] = ["relay2Onoff": .bool(relayOn), "relay3Onoff": .bool(false), "powGetSchuko1": .number(240)]
    if !silent.contains(sn) { quotas["cmsBattSoc"] = .number(level) }
    if let power = power[sn] {
      quotas["powGetSysGrid"] = .number(power.grid)
      quotas["powGetSysLoad"] = .number(power.load)
    }
    return quotas
  }

  func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {
    if let failure { throw failure }
    commands.append("\(sn) \(outlet.rawValue) \(on)")
    if losesAnswer {
      losesAnswer = false
      if outlet == .ac1 { relayOn = on }
      throw EcoFlowError.http(504)
    }
  }
}

@MainActor
final class MockNotifier: Notifier {
  private(set) var shown: [PowerAlert] = []
  private(set) var isPrepared = false

  func prepare() { isPrepared = true }
  func show(_ alert: PowerAlert) { shown.append(alert) }

  func take() -> [PowerAlert] {
    defer { shown = [] }
    return shown
  }
}

@MainActor
final class MockLoginItem: LoginItem {
  var isEnabled = false
  var needsApproval = false
  var error: Error?
  private(set) var openedSettings = false

  func set(_ enabled: Bool) throws {
    if let error { throw error }
    isEnabled = enabled
  }

  func openSystemSettings() { openedSettings = true }
}

let fakeCredentials = Credentials(accessKey: "fake-access", secretKey: "fake-secret", region: .global)

@MainActor
func account(_ api: MockAPI, store: MemoryStore = MemoryStore(.found(fakeCredentials)), defaults: UserDefaults = .standard,
             notifier: Notifier? = nil) -> AppModel {
  AppModel(store: store, startPolling: false, settleDelay: .zero, defaults: defaults, notifier: notifier, makeClient: { _ in api })
}

/// Empty settings for one test, removed after it.
@MainActor
func withDefaults(_ name: String, _ body: @MainActor (UserDefaults) async throws -> Void) async throws {
  let suite = "efbr-tests-\(name)"
  let defaults = UserDefaults(suiteName: suite)!
  defaults.removePersistentDomain(forName: suite)
  defer { defaults.removePersistentDomain(forName: suite) }
  try await body(defaults)
}

/// Waits for work a control action started in its own task.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<200 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return condition()
}

func releaseResponse(_ tag: String, status: Int = 200, url: URL = Project.latestRelease) -> (Data, URLResponse) {
  let body = #"{"tag_name":"\#(tag)","draft":false,"prerelease":false}"#
  return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
}

let sampleInfo = BuildInfo(info: [
  "CFBundleShortVersionString": "0.0.1", "AppPrerelease": "rc1", "AppCommit": "abc1234", "AppBuildDate": "2026-12-24",
])

@MainActor
func testIcon() -> NSImage {
  let icns = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/AppIcon.icns")
  return NSImage(contentsOf: icns)!
}
