import AppKit
import EcoFlowKit
import Testing
@testable import efbr

@MainActor
@Suite struct MenuBarLevelTests {
  @Test func showsTheLowestConnectedBattery() async {
    let model = account(MockAPI())
    await model.refresh()
    // The 18 % battery is offline.
    #expect(model.menuBarLevel == 51)
  }

  @Test func zeroIsAReading() async {
    let model = account(MockAPI(levels: [(0, true), (80, true)]))
    await model.refresh()
    #expect(model.menuBarLevel == 0)
  }

  @Test func noReadingBeforeTheFirstAnswer() {
    #expect(account(MockAPI()).menuBarLevel == nil)
  }

  @Test func sampleDevicesNeverReachTheMenuBar() async {
    let model = AppModel(store: MemoryStore(), startPolling: false)
    await model.refresh()
    #expect(model.isDemo)
    #expect(!model.devices.isEmpty)
    #expect(model.menuBarLevel == nil)
  }

  @Test func unreadBatteryHidesTheLevelAndItsOutlets() async throws {
    let api = MockAPI()
    await api.failQuotas("BK11MOCK1")
    let model = account(api)
    await model.refresh()
    #expect(model.menuBarLevel == nil)
    let unread = try #require(model.devices.first { $0.sn == "BK11MOCK1" })
    #expect(unread.readFailed)
    #expect(unread.outlets.isEmpty)
    #expect(StatusMenu.problem(of: unread) == "no data")
  }

  @Test func batteryAnsweringWithoutALevelHidesTheLevel() async {
    let api = MockAPI()
    await api.omitLevel("BK11MOCK1")
    let model = account(api)
    await model.refresh()
    #expect(model.devices.allSatisfy { !$0.readFailed })
    #expect(model.menuBarLevel == nil)
    // Its outlets were read, and the charge has no place in its row.
    #expect(model.devices.first { $0.sn == "BK11MOCK1" }.flatMap(StatusMenu.problem) == nil)
  }

  @Test(arguments: [(99.0, 99), (0, 0)]) func systemShowsTheChargeOfItsMainDevice(_ charge: Double, _ shown: Int) async {
    let api = MockAPI(levels: [(0, true), (charge, true), (0, true)])
    await api.setMain("BK11MOCK1")
    await api.addMicroinverter()
    let model = account(api)
    await model.refresh()
    #expect(model.menuBarLevel == shown)
    #expect(model.devices.filter(\.kind.isStreamBattery).map(\.batteryPercent) == [charge, charge, charge])
    #expect(model.devices.allSatisfy { !StatusMenu.reading(for: $0).contains("%") })
  }

  @Test func systemWithoutAReadableMainDeviceHasNoLevel() async {
    let api = MockAPI(levels: [(0, true), (99, false), (0, true)])
    await api.setMain("BK11MOCK1")
    let model = account(api)
    await model.refresh()
    #expect(model.menuBarLevel == nil)
    #expect(model.devices.allSatisfy { $0.batteryPercent == nil })
  }

  @Test func unreadBatteryDoesNotHideTheChargeOfItsSystem() async throws {
    let api = MockAPI(levels: [(0, true), (99, true)])
    await api.setMain("BK11MOCK1")
    await api.failQuotas("BK11MOCK0")
    let model = account(api)
    await model.refresh()
    #expect(model.menuBarLevel == 99)
    let unread = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    #expect(StatusMenu.reading(for: unread).isEmpty)
    #expect(StatusMenu.problem(of: unread) == "no data")
    #expect(unread.outlets.isEmpty)
  }

  @Test func batteryClosedToTheAPIDoesNotHideTheLevel() async throws {
    try await withDefaults("closed-level") { defaults in
      let api = MockAPI()
      await api.refuse("BK11MOCK1")
      let model = account(api, defaults: defaults)
      await model.refresh()
      #expect(model.menuBarLevel == 76)
      let closed = try #require(model.devices.first { $0.sn == "BK11MOCK1" })
      #expect(closed.isClosed && !model.visibleDevices.contains { $0.sn == closed.sn })
    }
  }

  @Test func microinverterDoesNotHideTheLevel() async throws {
    let api = MockAPI()
    await api.addMicroinverter()
    let model = account(api)
    await model.refresh()
    #expect(model.menuBarLevel == 51)
    let inverter = try #require(model.devices.first { $0.sn == "BK01MOCK" })
    #expect(StatusMenu.problem(of: inverter) == nil)
  }

  @Test func noSwitchingFromAStateThatCouldNotBeRefreshed() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let device = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    await api.fail(.http(500))
    await model.refresh()
    await api.fail(nil)
    await model.toggle(device, device.outlets[0])
    #expect(await api.commands.isEmpty)
    let menu = StatusMenu(model: model, versionTag: nil)
    _ = NSApplication.shared
    menu.rebuild()
    let rows = menu.menu.items.compactMap { $0.view as? DeviceRowView }.flatMap(\.buttons)
    #expect(!rows.isEmpty && rows.allSatisfy { !$0.isEnabled })
  }

  @Test func failedRefreshHidesTheOldLevelUntilTheNextAnswer() async {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    await api.fail(.http(500))
    await model.refresh()
    #expect(model.menuBarLevel == nil)
    #expect(model.lastError == "HTTP 500")
    await api.fail(nil)
    await model.refresh()
    #expect(model.menuBarLevel == 51)
    #expect(model.lastError == nil)
  }
}

@MainActor
@Suite struct KeyTests {
  @Test func readsTheStoreOnce() async {
    let store = MemoryStore(.found(fakeCredentials))
    let model = account(MockAPI(), store: store)
    await model.refresh()
    _ = model.hasStoredKeys
    _ = model.storedRegion
    #expect(store.reads == 1)
    #expect(model.storedRegion == .global)
  }

  @Test func forcedDemoDoesNotReadTheStore() {
    let store = MemoryStore(.found(fakeCredentials))
    let model = AppModel(store: store, forceDemo: true, startPolling: false)
    #expect(model.isDemo)
    #expect(store.reads == 0)
  }

  @Test func unreadableKeysAreReported() async {
    let model = AppModel(store: MemoryStore(.unreadable), startPolling: false)
    await model.refresh()
    #expect(model.isDemo)
    #expect(model.hasStoredKeys)
    #expect(model.lastError == AppModel.unreadableKeysMessage)
    #expect(model.menuBarLevel == nil)
  }

  @Test func saveTrimsAndSwitchesToTheAccount() async {
    let store = MemoryStore()
    let model = account(MockAPI(), store: store)
    #expect(model.saveKeys(accessKey: " fake-access\n", secretKey: "fake-secret ", region: .global))
    #expect(store.stored == .found(fakeCredentials))
    #expect(!model.isDemo)
    #expect(await eventually { model.menuBarLevel == 51 })
  }

  @Test func failedSaveChangesNothing() async {
    let store = MemoryStore()
    store.saves = false
    let model = account(MockAPI(), store: store)
    #expect(!model.saveKeys(accessKey: "a", secretKey: "b", region: .europe))
    #expect(model.isDemo)
    #expect(!model.hasStoredKeys)
  }

  @Test func failedForgetKeepsTheAccount() async {
    let store = MemoryStore(.found(fakeCredentials))
    store.deletes = false
    let model = account(MockAPI(), store: store)
    await model.refresh()
    #expect(!model.forgetKeys())
    #expect(model.hasStoredKeys)
    #expect(!model.isDemo)
    #expect(model.menuBarLevel == 51)
  }

  @Test func forgetReturnsToSampleDevices() async {
    let store = MemoryStore(.found(fakeCredentials))
    let model = account(MockAPI(), store: store)
    await model.refresh()
    #expect(model.forgetKeys())
    #expect(store.stored == .none)
    #expect(model.isDemo)
    #expect(model.menuBarLevel == nil)
    #expect(await eventually { model.devices.contains { $0.name == "STREAM Ultra" } })
  }
}

@MainActor
@Suite struct ToggleTests {
  @Test func sendsOneCommandToTheDevice() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let device = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    await model.toggle(device, device.outlets[1])
    #expect(await api.commands == ["BK11MOCK0 ac2 true"])
  }

  @Test func offlineDeviceIsNeverCommanded() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let device = try #require(model.devices.first { !$0.online })
    await model.toggle(device, Outlet(id: .ac1, isOn: false, watts: nil))
    #expect(await api.commands.isEmpty)
  }

  @Test func lostAnswerIsResolvedByReadingTheDevice() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let device = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    await api.loseNextAnswer()
    await model.toggle(device, device.outlets[0])
    let after = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    #expect(!after.outlets[0].isOn)
    #expect(model.lastError == "STREAM 0 AC1: HTTP 504")
    #expect(!model.refreshFailed)
    // The next click therefore switches it back on instead of repeating the command.
    await model.toggle(after, after.outlets[0])
    #expect(await api.commands == ["BK11MOCK0 ac1 false", "BK11MOCK0 ac1 true"])
  }

  @Test func failedCommandRestoresTheSwitch() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let device = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    await api.fail(.http(503))
    await model.toggle(device, device.outlets[0])
    #expect(model.devices.first { $0.sn == "BK11MOCK0" }?.outlets[0].isOn == true)
    #expect(model.lastError == "STREAM 0 AC1: HTTP 503")
    #expect(model.pending.isEmpty)
  }
}

@MainActor
@Suite struct ChargeLimitTests {
  private func station() async throws -> (MockAPI, AppModel, DeviceSnapshot) {
    let api = MockAPI()
    await api.addStation(50)
    let model = account(api)
    await model.refresh()
    return (api, model, try #require(model.devices.first { $0.kind == .powerStation }))
  }

  @Test func sendsTheChosenLimitOnce() async throws {
    let (api, model, device) = try await station()
    await model.setChargeLimit(device, watts: 1200)
    #expect(await api.commands.isEmpty)
    await model.setChargeLimit(device, watts: 400)
    #expect(await api.commands == ["R331MOCK0 limit 400"])
    #expect(model.devices.first { $0.sn == device.sn }?.chargeLimit == 400 && model.pending.isEmpty)
    // The row drawn before still shows 1200.
    await model.setChargeLimit(device, watts: 600)
    #expect(await api.commands.count == 1)
  }

  @Test func failedCommandKeepsTheOldLimit() async throws {
    let (api, model, device) = try await station()
    await api.fail(.http(503))
    await model.setChargeLimit(device, watts: 400)
    #expect(model.devices.first { $0.sn == device.sn }?.chargeLimit == 1200)
    #expect(model.lastError == "Garage charging limit: HTTP 503")
  }

  /// An accepted command is no proof: the menu shows what the device reports.
  @Test func unconfirmedLimitIsNotShown() async throws {
    let (api, model, device) = try await station()
    await api.ignoreLimits()
    await model.setChargeLimit(device, watts: 400)
    #expect(await api.commands.count == 1)
    #expect(model.devices.first { $0.sn == device.sn }?.chargeLimit == 1200 && model.pending.isEmpty)
    await api.failAfterLimit(.http(500))
    await model.setChargeLimit(device, watts: 600)
    #expect(await api.commands.count == 2)
    #expect(model.devices.first { $0.sn == device.sn }?.chargeLimit == 1200 && model.refreshFailed)
  }

  /// Follows the model as the app delegate does.
  private func follow(_ status: StatusMenu) {
    withObservationTracking { status.rebuild() } onChange: { Task { @MainActor in follow(status) } }
  }

  /// A reading of every 60 s must not close the submenu under the pointer.
  @Test func openSubmenuWaitsWithTheNextReading() async throws {
    _ = NSApplication.shared
    let api = MockAPI()
    await api.addStation(64)
    let model = account(api)
    await model.refresh()
    let status = StatusMenu(model: model, versionTag: nil)
    func title() -> String? { status.menu.items.first { $0.hasSubmenu }?.title }
    follow(status)
    status.menuWillOpen(status.menu)
    let parent = try #require(status.menu.items.first { $0.hasSubmenu }), submenu = try #require(parent.submenu)
    submenu.delegate?.menuWillOpen?(submenu)
    try await api.setChargeLimit(sn: "R331MOCK0", watts: 400)
    await model.refresh()
    try await Task.sleep(for: .milliseconds(100))
    status.menuDidClose(NSMenu())
    try await Task.sleep(for: .milliseconds(100))
    #expect(status.menu.items.contains { $0 === parent })
    submenu.delegate?.menuDidClose?(submenu)
    #expect(await eventually { title() == "AC charging limit: 400 W" })
    // The menu itself is still open and follows every change again.
    try await api.setChargeLimit(sn: "R331MOCK0", watts: 600)
    await model.refresh()
    #expect(await eventually { title() == "AC charging limit: 600 W" })
    await api.fail(.http(500))
    await model.refresh()
    #expect(await eventually { status.menu.items.first { $0.hasSubmenu }?.isEnabled == false })
    status.menuDidClose(status.menu)
  }

  @Test func submenuSaysThatTheLimitIsBeingSet() async throws {
    let api = MockAPI()
    await api.addStation(50)
    let model = AppModel(store: MemoryStore(.found(fakeCredentials)), startPolling: false, settleDelay: .milliseconds(200),
                         makeClient: { _ in api })
    await model.refresh()
    let device = try #require(model.devices.first { $0.kind == .powerStation })
    let command = Task { await model.setChargeLimit(device, watts: 400) }
    #expect(await eventually { model.pendingChargeLimit(device) == 400 })
    _ = NSApplication.shared
    let status = StatusMenu(model: model, versionTag: nil)
    status.rebuild()
    let parent = try #require(status.menu.items.first { $0.hasSubmenu })
    #expect(parent.title == "AC charging limit: setting 400 W…" && !parent.isEnabled)
    await command.value
    status.rebuild()
    #expect(status.menu.items.first { $0.hasSubmenu }?.title == "AC charging limit: 400 W")
  }

  @Test func submenuSendsTheChoice() async throws {
    let (api, model, _) = try await station()
    _ = NSApplication.shared
    let status = StatusMenu(model: model, versionTag: nil)
    status.rebuild()
    let parent = try #require(status.menu.items.first { $0.hasSubmenu })
    #expect(parent.title == "AC charging limit: 1200 W")
    let choices = try #require(parent.submenu)
    #expect(choices.items.map(\.title) == ["200 W", "400 W", "600 W", "800 W", "1000 W", "1200 W"])
    #expect(choices.items.map(\.state) == [.off, .off, .off, .off, .off, .on])
    choices.performActionForItem(at: 2)
    var sent: [String] = []
    for _ in 0..<200 where sent.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
      sent = await api.commands
    }
    #expect(sent == ["R331MOCK0 limit 600"])
  }
}

@MainActor
@Suite struct OutletAlarmTests {
  @Test func outletOffIsSeenOnlyOnVisibleConnectedBatteries() async throws {
    try await withDefaults("alarm") { defaults in
      let api = MockAPI(levels: [(50, true)])
      let model = account(api, defaults: defaults)
      #expect(!model.hasOutletOff)
      await model.refresh()
      let device = try #require(model.devices.first)
      // AC2 of the mock is always off.
      #expect(model.hasOutletOff)
      await api.fail(.http(500))
      await model.refresh()
      #expect(model.hasOutletOff)
      model.setHidden(true, sn: device.sn)
      #expect(!model.hasOutletOff)
      let demo = AppModel(store: MemoryStore(), startPolling: false, defaults: defaults)
      await demo.refresh()
      #expect(!demo.hasOutletOff)
      let offline = account(MockAPI(levels: [(50, false)]), defaults: defaults)
      await offline.refresh()
      #expect(!offline.hasOutletOff)
    }
  }

  @Test func warningStaysWithoutACurrentCharge() async throws {
    try await withDefaults("alarm-state") { defaults in
      let api = MockAPI(levels: [(50, true)])
      let model = account(api, defaults: defaults)
      #expect(model.indicator == .noData(outletOff: false))
      await model.refresh()
      #expect(model.indicator == .charge(50, isCharging: false, outletOff: true))
      await api.fail(.http(500))
      await model.refresh()
      #expect(model.indicator == .noData(outletOff: true))
      model.setEnabled(false)
      #expect(model.indicator == .off)
    }
  }
}

@MainActor
@Suite struct IndicatorTests {
  @Test func missingKeysDifferFromMissingData() async {
    let empty = AppModel(store: MemoryStore(), startPolling: false)
    #expect(empty.indicator == .noKey)
    await empty.refresh()
    #expect(empty.indicator == .noKey)
    // The keys are there, but macOS did not give them.
    let unreadable = AppModel(store: MemoryStore(.unreadable), startPolling: false)
    await unreadable.refresh()
    #expect(unreadable.indicator == .noData(outletOff: false))
    // Nor does the sample mode know: it does not look for the keys.
    let forced = AppModel(store: MemoryStore(.found(fakeCredentials)), forceDemo: true, startPolling: false)
    await forced.refresh()
    #expect(forced.indicator == .noData(outletOff: false))
    forced.forgetKeys()
    #expect(forced.indicator == .noKey)
  }

  /// The power of a whole STREAM system decides, because the charge is also the one of the system.
  @Test func boltBelongsToTheShownBattery() async throws {
    try await withDefaults("charging") { defaults in
      let api = MockAPI(levels: [(76, true), (51, true)])
      await api.setRelay(true)
      let model = account(api, defaults: defaults)
      await api.setPower("BK11MOCK0", grid: 1000, load: 100)
      await model.refresh()
      #expect(model.indicator == .charge(51, isCharging: false, outletOff: true))
      await api.setPower("BK11MOCK1", grid: 1000, load: 100)
      await model.refresh()
      #expect(model.indicator == .charge(51, isCharging: true, outletOff: true))
      await api.fail(.http(500))
      await model.refresh()
      #expect(model.indicator == .noData(outletOff: true))
    }
  }
}

/// Answers each call only when the test releases it, so the order is under control.
actor GatedAPI: EcoFlowAPI {
  private var lists: [CheckedContinuation<Double, Never>] = []
  private var commands: [CheckedContinuation<Void, Never>] = []
  private var level = 0.0
  private var listsFail = false
  private(set) var quotaCalls = 0
  private(set) var cancelledCommands = 0

  func failLists() { listsFail = true }

  var waitingLists: Int { lists.count }
  var waitingCommands: Int { commands.count }

  func answerList(_ index: Int, level: Double) { lists.remove(at: index).resume(returning: level) }
  func finishCommand() { commands.removeFirst().resume() }

  private var commandFails = false
  func failNextCommand() { commandFails = true }

  func devices() async throws -> [DeviceListItem] {
    if listsFail { throw EcoFlowError.http(500) }
    level = await withCheckedContinuation { lists.append($0) }
    return [DeviceListItem(sn: "BK11GATE", name: "STREAM", online: true)]
  }

  func allQuotas(sn: String) async throws -> [String: JSONValue] {
    quotaCalls += 1
    return ["cmsBattSoc": .number(level), "relay2Onoff": .bool(false), "relay3Onoff": .bool(false)]
  }

  func mainSerial(sn: String) async throws -> String { sn }

  func setChargeLimit(sn: String, watts: Int) async throws {}

  func setOutlet(sn: String, kind: DeviceKind, outlet: OutletID, on: Bool) async throws {
    if commandFails {
      commandFails = false
      throw EcoFlowError.http(504)
    }
    await withCheckedContinuation { commands.append($0) }
    if Task.isCancelled { cancelledCommands += 1 }
  }
}

@MainActor
@Suite struct OrderingTests {
  private func wait(_ condition: () async -> Bool) async {
    for _ in 0..<500 {
      if await condition() { return }
      try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("timed out")
  }

  private func model(_ api: GatedAPI, defaults: UserDefaults = .standard) -> AppModel {
    AppModel(store: MemoryStore(.found(fakeCredentials)), startPolling: false, settleDelay: .zero,
             defaults: defaults, makeClient: { _ in api })
  }

  @Test func olderAnswerNeverReplacesANewerOne() async {
    let api = GatedAPI()
    let model = model(api)
    let older = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    let newer = Task { await model.refresh() }
    await wait { await api.waitingLists == 2 }
    await api.answerList(1, level: 40)
    await newer.value
    #expect(model.isLoading)
    await api.answerList(0, level: 90)
    await older.value
    #expect(model.menuBarLevel == 40)
    #expect(!model.isLoading)
  }

  @Test func refreshStartedDuringACommandCannotUndoIt() async throws {
    let api = GatedAPI()
    let model = model(api)
    let first = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    await api.answerList(0, level: 50)
    await first.value
    let device = try #require(model.devices.first)
    let command = Task { await model.toggle(device, device.outlets[0]) }
    await wait { await api.waitingCommands == 1 }
    let early = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    // The answer still has the old relay state.
    await api.answerList(0, level: 50)
    await early.value
    #expect(model.devices.first?.outlets[0].isOn == true)
    await api.failLists()
    await api.finishCommand()
    await command.value
    #expect(model.devices.first?.outlets[0].isOn == true)
    #expect(model.pending.isEmpty)
  }

  @Test func forgottenKeysStartNoFurtherRequests() async {
    let api = GatedAPI()
    let model = model(api)
    let refresh = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    #expect(model.forgetKeys())
    await api.answerList(0, level: 50)
    await refresh.value
    #expect(await api.quotaCalls == 0)
  }

  @Test func switchingOffCancelsARunningCommand() async throws {
    let defaults = try #require(UserDefaults(suiteName: "efbr-tests-cancel"))
    defaults.removePersistentDomain(forName: "efbr-tests-cancel")
    defer { defaults.removePersistentDomain(forName: "efbr-tests-cancel") }
    let api = GatedAPI()
    let model = model(api, defaults: defaults)
    let first = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    await api.answerList(0, level: 50)
    await first.value
    let device = try #require(model.devices.first)
    let command = Task { await model.toggle(device, device.outlets[0]) }
    await wait { await api.waitingCommands == 1 }
    model.setEnabled(false)
    await api.finishCommand()
    await command.value
    #expect(await api.cancelledCommands == 1)
    #expect(await api.waitingLists == 0)
    #expect(model.pending.isEmpty)
  }

  @Test func commandCancelledBeforeItStartsSendsNothing() async throws {
    let defaults = try #require(UserDefaults(suiteName: "efbr-tests-early"))
    defaults.removePersistentDomain(forName: "efbr-tests-early")
    defer { defaults.removePersistentDomain(forName: "efbr-tests-early") }
    let api = MockAPI()
    let model = AppModel(store: MemoryStore(.found(fakeCredentials)), startPolling: false, settleDelay: .zero,
                         defaults: defaults, makeClient: { _ in api })
    await model.refresh()
    let device = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    // Both wait for the main actor, so the app is off before the task of the command starts.
    let command = Task { await model.toggle(device, device.outlets[0]) }
    let off = Task {
      #expect(model.isPending(device, device.outlets[0]))
      model.setEnabled(false)
    }
    await command.value
    await off.value
    #expect(await api.commands.isEmpty)
  }

  @Test func lostAnswerKeepsTheSwitchBlockedUntilALaterReadApplies() async throws {
    let api = GatedAPI()
    let model = model(api)
    let first = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    await api.answerList(0, level: 50)
    await first.value
    let device = try #require(model.devices.first)
    await api.failNextCommand()
    let command = Task { await model.toggle(device, device.outlets[0]) }
    // The read that confirms the command is superseded by another one.
    await wait { await api.waitingLists == 1 }
    let newer = Task { await model.refresh() }
    await wait { await api.waitingLists == 2 }
    await api.answerList(0, level: 50)
    await command.value
    #expect(model.isPending(device, device.outlets[0]))
    await api.answerList(0, level: 50)
    await newer.value
    #expect(!model.isPending(device, device.outlets[0]))
  }

  @Test func staleClickSendsNothing() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let seen = try #require(model.devices.first { $0.sn == "BK11MOCK0" })
    let account = model.account
    // The relay the user saw as On has been switched elsewhere since.
    await api.setRelay(false)
    await model.refresh()
    await model.toggle(seen, seen.outlets[0])
    #expect(await api.commands.isEmpty)
    // A click made before the keys changed.
    await api.setRelay(true)
    model.saveKeys(accessKey: "x", secretKey: "y", region: .europe)
    await model.refresh()
    await model.toggle(seen, seen.outlets[0], account: account)
    #expect(await api.commands.isEmpty)
  }

  @Test func rowDrawnBeforeAChangeSendsNothing() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    _ = NSApplication.shared
    let menu = StatusMenu(model: model, versionTag: nil)
    menu.rebuild()
    let item = try #require(menu.menu.items.first { $0.accessibilityLabel() == "STREAM 0" })
    let button = try #require((item.view as? DeviceRowView)?.buttons.first)
    // The relay changes and the row is not redrawn yet: it still shows On.
    await api.setRelay(false)
    await model.refresh()
    button.performClick(nil)
    try await Task.sleep(for: .milliseconds(50))
    #expect(await api.commands.isEmpty)
  }

  @Test func commandOfTheOldAccountLeavesTheNewOnePending() async throws {
    let api = GatedAPI()
    let model = model(api)
    let first = Task { await model.refresh() }
    await wait { await api.waitingLists == 1 }
    await api.answerList(0, level: 50)
    await first.value
    let device = try #require(model.devices.first)
    let old = Task { await model.toggle(device, device.outlets[0]) }
    await wait { await api.waitingCommands == 1 }
    model.saveKeys(accessKey: "x", secretKey: "y", region: .europe)
    await wait { await api.waitingLists == 1 }
    await api.answerList(0, level: 50)
    await wait { !model.devices.isEmpty }
    let new = Task { await model.toggle(device, device.outlets[0]) }
    await wait { await api.waitingCommands == 2 }
    await api.finishCommand()
    await old.value
    #expect(model.isPending(device, device.outlets[0]))
    await api.finishCommand()
    await wait { await api.waitingLists == 1 }
    await api.answerList(0, level: 50)
    await new.value
    #expect(!model.isPending(device, device.outlets[0]))
  }
}
