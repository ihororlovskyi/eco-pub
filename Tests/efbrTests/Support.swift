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

  private var deviceName: String?

  func rename(_ name: String) { deviceName = name }

  func setRelay(_ on: Bool) { relayOn = on }

  /// The next command reaches the device, but its answer is lost.
  func loseNextAnswer() { losesAnswer = true }

  func devices() async throws -> [DeviceListItem] {
    if let failure { throw failure }
    return levels.indices.map { DeviceListItem(sn: "BK11MOCK\($0)", name: deviceName ?? "STREAM \($0)", online: levels[$0].1) }
  }

  func allQuotas(sn: String) async throws -> [String: JSONValue] {
    if unreadable.contains(sn) { throw EcoFlowError.http(500) }
    let level = levels[Int(String(sn.last!))!].0
    var quotas: [String: JSONValue] = ["relay2Onoff": .bool(relayOn), "relay3Onoff": .bool(false), "powGetSchuko1": .number(240)]
    if !silent.contains(sn) { quotas["soc"] = .number(level) }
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
func account(_ api: MockAPI, store: MemoryStore = MemoryStore(.found(fakeCredentials))) -> AppModel {
  AppModel(store: store, startPolling: false, settleDelay: .zero, makeClient: { _ in api })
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
