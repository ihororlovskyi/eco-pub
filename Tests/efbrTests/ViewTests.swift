import AppKit
import EcoFlowKit
import Testing
@testable import efbr

@MainActor
@Suite struct MenuTests {
  func menu(_ model: AppModel) -> NSMenu {
    _ = NSApplication.shared
    let status = StatusMenu(model: model, versionTag: "v0.0.1-rc1")
    status.rebuild()
    // The menu only holds its target weakly.
    retained.append(status)
    return status.menu
  }

  @Test func aboutComesFirstAndServiceItemsLast() {
    let items = menu(AppModel(store: MemoryStore(), startPolling: false)).items
    #expect(items.first?.title == "About EcoPub")
    #expect(items.first?.accessibilityLabel() == "About EcoPub v0.0.1-rc1")
    #expect(items[1].isSeparatorItem && items[2].title == "Enabled" && items[2].state == .on)
    #expect(items[3].isSeparatorItem)
    let tail = items.suffix(5).map { $0.isSeparatorItem ? "-" : $0.title }
    #expect(tail == ["-", "Settings…", "Check for Updates…", "-", "Quit EcoPub"])
    #expect(items.suffix(5).map(\.keyEquivalent) == ["", ",", "", "", "q"])
  }

  func buttons(_ menu: NSMenu, _ device: String? = nil) -> [OutletButton] {
    menu.items.filter { device == nil || $0.accessibilityLabel() == device }
      .compactMap { $0.view as? DeviceRowView }.flatMap(\.buttons)
  }

  @Test func everyKnownOutletHasAButton() async {
    let model = account(MockAPI())
    await model.refresh()
    let outlets = buttons(menu(model))
    #expect(outlets.map(\.title) == ["AC1", "AC2", "AC1", "AC2"])
    #expect(outlets.map(\.isEnabled) == [true, true, true, true])
    let demo = AppModel(store: MemoryStore(), startPolling: false)
    await demo.refresh()
    let sample = menu(demo)
    #expect(buttons(sample, "STREAM Pro").map(\.detail) == ["off", "23 W"])
    #expect(buttons(sample, "Smart Plug").map(\.title) == ["On"])
    // The offline plug has no known relay state, so it has no button.
    #expect(sample.items.contains { $0.accessibilityLabel() == "Spare Plug" })
    #expect(buttons(sample, "Spare Plug").isEmpty)
  }

  @Test func onlyTheButtonSwitchesItsOutlet() async throws {
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let built = menu(model)
    #expect(built.items.filter { $0.view is DeviceRowView }.allSatisfy { $0.action == nil })
    try #require(buttons(built, "STREAM 0").last).performClick(nil)
    var sent: [String] = []
    for _ in 0..<200 where sent.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
      sent = await api.commands
    }
    #expect(sent == ["BK11MOCK0 ac2 true"])
  }

  @Test func snapshotFlagWritesAPicture() async throws {
    _ = NSApplication.shared
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    #expect(await SnapshotRenderer.render(to: url) == 0)
    let picture = try #require(NSBitmapImageRep(data: Data(contentsOf: url)))
    let width = CGFloat(picture.pixelsWide) / 2
    #expect(width >= MenuRowView.minimumWidth && width < 370)
  }

  /// At the width NSMenu computes, every button and the version end at one inset.
  @Test func rightColumnEndsWhereTheShortcutsDo() async throws {
    _ = NSApplication.shared
    let model = account(MockAPI())
    await model.refresh()
    let status = StatusMenu(model: model, versionTag: "v0.0.1-rc1")
    status.rebuild()
    let width = status.menu.size.width
    #expect(width == MenuRowView.minimumWidth)
    let preview = SnapshotRenderer.preview(of: status)
    preview.layoutSubtreeIfNeeded()
    var ends: [CGFloat] = []
    for case let row as MenuRowView in preview.subviews.flatMap(\.subviews) {
      #expect(row.frame.width == width)
      row.layoutSubtreeIfNeeded()
      // Note rows are wrapped text; the others end with the right column.
      guard let stack = row.stack, stack.arrangedSubviews.count > 1,
            let last = stack.arrangedSubviews.last, last.frame.width > 8 else { continue }
      ends.append(width - (stack.frame.minX + last.alignmentRect(forFrame: last.frame).maxX))
    }
    #expect(ends.count >= 3)
    #expect(ends.allSatisfy { abs($0 - MenuRowView.trailingInset) <= 1 }, "\(ends)")
    #expect(abs(width - status.versionLabel.frame.maxX - (MenuRowView.trailingInset - 2)) <= 1)
  }

  @Test func reopeningDoesNotWidenTheMenu() async {
    let model = account(MockAPI())
    await model.refresh()
    let built = menu(model)
    built.delegate?.menuNeedsUpdate?(built)
    let width = built.size.width
    for row in built.items.compactMap(\.view) { row.setFrameSize(NSSize(width: width, height: row.frame.height)) }
    built.delegate?.menuNeedsUpdate?(built)
    #expect(built.size.width == width)
  }

  @Test func switchedOffMenuKeepsOnlyTheServiceItems() async throws {
    let defaults = try #require(UserDefaults(suiteName: "efbr-tests-off"))
    defaults.removePersistentDomain(forName: "efbr-tests-off")
    defer { defaults.removePersistentDomain(forName: "efbr-tests-off") }
    let api = MockAPI()
    let model = AppModel(store: MemoryStore(.found(fakeCredentials)), startPolling: false, settleDelay: .zero,
                         defaults: defaults, makeClient: { _ in api })
    await model.refresh()
    #expect(model.menuBarLevel == 51)
    let device = try #require(model.devices.first), outlet = try #require(device.outlets.first)
    let on = menu(model)
    on.performActionForItem(at: 2)
    #expect(!model.isEnabled && model.menuBarLevel == nil)
    let items = menu(model).items
    #expect(items[2].state == .off)
    #expect(items.map { $0.isSeparatorItem ? "-" : $0.title } == [
      "About EcoPub", "-", "Enabled", "-", "Settings…", "Check for Updates…", "-", "Quit EcoPub",
    ])
    // Nothing is read or sent while off, also from a row drawn before.
    await model.refresh()
    #expect(model.devices.isEmpty)
    await model.toggle(device, outlet)
    #expect(await api.commands.isEmpty)
    // The choice survives a restart.
    #expect(!AppModel(store: MemoryStore(), startPolling: false, defaults: defaults).isEnabled)
    let form = SettingsWindow(model: model, loginItem: MockLoginItem())
    form.reload()
    #expect(form.enabled.state == .off)
    form.enabled.performClick(nil)
    #expect(model.isEnabled)
    #expect(await eventually { model.menuBarLevel == 51 })
  }

  @Test func longNamesDoNotWidenTheMenu() async {
    _ = NSApplication.shared
    let api = MockAPI()
    let model = account(api)
    await model.refresh()
    let normal = menu(model).size.width
    await api.rename(String(repeating: "Very long device name ", count: 6))
    await model.refresh()
    #expect(menu(model).size.width == normal)
  }

  @Test func deviceReadings() {
    let on = Outlet(id: .ac1, isOn: true, watts: 200)
    var device = DeviceSnapshot(sn: "BK11", name: "a", online: true, kind: .streamWithTwoOutlets,
                                batteryPercent: 51, outlets: [on, Outlet(id: .ac2, isOn: true, watts: 40)])
    // The charge of the whole system is not the one of this battery.
    #expect(StatusMenu.reading(for: device).isEmpty)
    #expect(StatusMenu.problem(of: device) == nil)
    var station = DeviceSnapshot(sn: "R331", name: "b", online: true, kind: .powerStation, batteryPercent: 99, outlets: [])
    #expect(StatusMenu.reading(for: station) == "99%")
    station.outputWatts = 92
    #expect(StatusMenu.reading(for: station) == "99% · 92 W out")
    station.inputWatts = 123
    #expect(StatusMenu.reading(for: station) == "99% · 123 W in · 92 W out")
    station.inputWatts = nil
    device.inputWatts = 2138.4
    #expect(StatusMenu.reading(for: device) == "2138 W in")
    device.ownPercent = 77.4
    device.outputWatts = 366
    #expect(StatusMenu.reading(for: device) == "77% · 2138 W in · 366 W out")
    station.batteryPercent = nil
    #expect(StatusMenu.reading(for: station) == "92 W out" && StatusMenu.problem(of: station) == "no data")
    // It still has its outlets and its own charge, so it stays in the menu.
    device.isUnsupported = true
    #expect(StatusMenu.problem(of: device) == nil && !device.isClosed)
    device.online = false
    #expect(StatusMenu.problem(of: device) == "offline")
  }
}

@MainActor private var retained: [StatusMenu] = []

@MainActor
@Suite struct HiddenDeviceTests {
  private func names(_ model: AppModel) -> [String] {
    _ = NSApplication.shared
    let status = StatusMenu(model: model, versionTag: nil)
    status.rebuild()
    return status.menu.items.filter { $0.view is DeviceRowView }.compactMap { $0.accessibilityLabel() }
  }

  private func form(_ model: AppModel) -> SettingsWindow {
    let form = SettingsWindow(model: model, loginItem: MockLoginItem())
    form.reload()
    form.select(.devices)
    return form
  }

  @Test func checkboxHidesTheDeviceAndItsCharge() async throws {
    try await withDefaults("hide") { defaults in
      let api = MockAPI(), model = account(api, defaults: defaults)
      await model.refresh()
      let form = form(model)
      #expect(form.deviceBoxes.map { $0.accessibilityLabel() } == ["Show STREAM 0", "Show STREAM 1", "Show STREAM 2"])
      #expect(form.deviceBoxes.allSatisfy { $0.state == .on })
      form.deviceBoxes[1].performClick(nil)
      #expect(names(model) == ["STREAM 0", "STREAM 2"])
      #expect(model.menuBarLevel == 76)
      // The choice survives a refresh and a restart, and a hidden device can be brought back.
      await model.refresh()
      #expect(names(model) == ["STREAM 0", "STREAM 2"])
      let next = account(api, defaults: defaults)
      await next.refresh()
      let reopened = self.form(next)
      #expect(reopened.deviceBoxes.map(\.state) == [.on, .off, .on])
      reopened.deviceBoxes[1].performClick(nil)
      #expect(names(next).count == 3 && next.menuBarLevel == 51)
    }
  }

  @Test func deviceClosedToTheAPIIsOnlyInSettings() async throws {
    try await withDefaults("closed") { defaults in
      let api = MockAPI()
      let model = account(api, defaults: defaults)
      await model.refresh()
      let form = form(model)
      let texts = { Self.texts(in: form.deviceList) }
      #expect(names(model).count == 3 && form.deviceBoxes[1].isEnabled && !texts().contains(SettingsWindow.closedNote))

      await api.refuse("BK11MOCK1")
      await model.refresh()
      form.showDevices()
      #expect(names(model) == ["STREAM 0", "STREAM 2"])
      #expect(form.deviceBoxes.map(\.state) == [.on, .off, .on])
      #expect(form.deviceBoxes.map(\.isEnabled) == [true, false, true])
      #expect(texts().filter { $0 == SettingsWindow.closedNote }.count == 1)
      // The choice of the user is kept for the day EcoFlow opens the device.
      #expect(!model.isHidden(model.devices[1]))
    }
  }

  @Test func closedDeviceStaysOutOfTheMenuWithoutAnAnswer() async throws {
    try await withDefaults("closed-later") { defaults in
      let api = MockAPI()
      await api.refuse("BK11MOCK1")
      await account(api, defaults: defaults).refresh()

      // Also after a new start of the app.
      let model = account(api, defaults: defaults)
      await api.setOnline(1, false)
      await model.refresh()
      #expect(names(model) == ["STREAM 0", "STREAM 2"])
      await api.setOnline(1, true)
      await api.failQuotas("BK11MOCK1")
      await model.refresh()
      #expect(names(model) == ["STREAM 0", "STREAM 2"])

      // EcoFlow has opened it.
      let opened = account(MockAPI(), defaults: defaults)
      await opened.refresh()
      #expect(names(opened).count == 3)
      #expect(defaults.stringArray(forKey: AppModel.closedKey) == [])
    }
  }

  private static func texts(in list: NSTableView) -> [String] {
    func all(_ view: NSView) -> [String] {
      (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(all)
    }
    return (0..<list.numberOfRows).compactMap { list.view(atColumn: 0, row: $0, makeIfNecessary: true) }.flatMap(all)
  }

  @Test func onlyAChargingDeviceHasABoltInItsBattery() async throws {
    let api = MockAPI(levels: [(50, true), (50, true)]), model = account(api)
    // The system of both batteries charges; the second one discharges.
    await api.setMain("BK11MOCK0")
    await api.setPower("BK11MOCK0", grid: 1000, load: 100)
    await api.report("BK11MOCK0", ["soc": .number(50), "bmsChgDsgState": .number(2)])
    await api.report("BK11MOCK1", ["soc": .number(50), "bmsChgDsgState": .number(1)])
    await model.refresh()
    #expect(model.devices.map(\.isCharging) == [true, true])
    _ = NSApplication.shared
    let status = StatusMenu(model: model, versionTag: nil)
    status.rebuild()
    @MainActor func images(_ view: NSView) -> [NSImage] {
      (view as? NSImageView)?.image.map { [$0] } ?? view.subviews.flatMap(images)
    }
    let batteries = status.menu.items.compactMap { $0.view as? DeviceRowView }.compactMap { images($0).first }
    #expect(batteries.map { $0.accessibilityDescription == "charging" } == [true, false])
  }

  @Test func draggedDeviceKeepsItsPlace() async throws {
    try await withDefaults("order") { defaults in
      let api = MockAPI(), model = account(api, defaults: defaults)
      await model.refresh()
      let form = form(model)
      #expect(form.deviceList.numberOfRows == 3)
      // The places between the rows are counted with the dragged one.
      #expect(form.moveDevice(from: 0, to: 3))
      #expect(names(model) == ["STREAM 1", "STREAM 2", "STREAM 0"])
      #expect(form.deviceBoxes.map { $0.accessibilityLabel() } == ["Show STREAM 1", "Show STREAM 2", "Show STREAM 0"])
      #expect(form.moveDevice(from: 2, to: 1))
      #expect(names(model) == ["STREAM 1", "STREAM 0", "STREAM 2"])
      // Dropped where it was.
      #expect(form.moveDevice(from: 1, to: 1) && form.moveDevice(from: 1, to: 2))
      #expect(names(model) == ["STREAM 1", "STREAM 0", "STREAM 2"])
      #expect(!form.moveDevice(from: 7, to: 0))
      // The same through VoiceOver.
      let up = try #require(form.deviceBoxes[1].accessibilityCustomActions()?.first)
      #expect(up.handler?() == true)
      #expect(names(model) == ["STREAM 0", "STREAM 1", "STREAM 2"])
      #expect(form.deviceBoxes[0].accessibilityCustomActions()?.first?.handler?() == false)
      #expect(form.moveDevice(from: 2, to: 0))
      // The order survives a refresh and a restart, a new device comes last, and no serial number is saved.
      await api.addStation(20)
      await model.refresh()
      #expect(names(model) == ["STREAM 2", "STREAM 0", "STREAM 1", "Garage"])
      let next = account(api, defaults: defaults)
      await next.refresh()
      #expect(names(next) == ["STREAM 2", "STREAM 0", "STREAM 1", "Garage"])
      #expect(defaults.stringArray(forKey: AppModel.orderKey)?.contains { $0.contains("MOCK") } == false)
    }
  }

  @Test func hiddenMainDeviceStillGivesTheCharge() async throws {
    try await withDefaults("main") { defaults in
      let api = MockAPI(levels: [(0, true), (99, true)])
      await api.setMain("BK11MOCK1")
      let model = account(api, defaults: defaults)
      model.setHidden(true, sn: "BK11MOCK1")
      await model.refresh()
      #expect(names(model) == ["STREAM 0"])
      #expect(model.menuBarLevel == 99)
    }
  }

  @Test func serialNumbersAreNotWrittenToTheSettings() async throws {
    try await withDefaults("sn") { defaults in
      account(MockAPI(), defaults: defaults).setHidden(true, sn: "BK11MOCK1")
      let stored = try #require(defaults.stringArray(forKey: AppModel.hiddenKey))
      #expect(stored.count == 1 && !stored[0].contains("BK11MOCK1"))
    }
  }

  @Test func menuSaysThatEverythingIsHidden() async throws {
    try await withDefaults("all") { defaults in
      let model = account(MockAPI(), defaults: defaults)
      await model.refresh()
      for device in model.devices { model.setHidden(true, sn: device.sn) }
      #expect(names(model).isEmpty && model.menuBarLevel == nil)
      let status = StatusMenu(model: model, versionTag: nil)
      status.rebuild()
      let notes = status.menu.items.compactMap { ($0.view as? MenuRowView)?.stack?.arrangedSubviews.first as? NSTextField }
      #expect(notes.contains { $0.stringValue.hasPrefix("No devices to show") })
    }
  }

  /// A power station in use must not pass for the charge of the STREAM system.
  @Test func powerStationReachesTheMenuBarOnlyWithoutSTREAM() async throws {
    try await withDefaults("station") { defaults in
      let api = MockAPI(levels: [(76, true)])
      await api.addStation(20)
      let model = account(api, defaults: defaults)
      await model.refresh()
      #expect(names(model) == ["STREAM 0", "Garage"])
      #expect(model.menuBarLevel == 76)
      model.setHidden(true, sn: "BK11MOCK0")
      #expect(model.menuBarLevel == 20)
      // A connected station that could not be read may be the lowest one.
      await api.failQuotas("R331MOCK0")
      await model.refresh()
      #expect(model.menuBarLevel == nil)
      #expect(model.devices.first { $0.sn == "R331MOCK0" }?.kind == .powerStation)
    }
  }

  /// Without a model only its values tell a power station, so an unread device may be one.
  @Test func unreadUnknownDeviceHidesTheChargeOfTheOthers() async throws {
    try await withDefaults("unknown") { defaults in
      let api = MockAPI(levels: [(76, true)])
      await api.addStation(20, product: nil)
      await api.addStation(60)
      let model = account(api, defaults: defaults)
      model.setHidden(true, sn: "BK11MOCK0")
      await model.refresh()
      #expect(model.menuBarLevel == 20)
      await api.failQuotas("R331MOCK0")
      await model.refresh()
      #expect(model.menuBarLevel == nil)
      // Beside a STREAM battery the menu bar does not count it.
      model.setHidden(false, sn: "BK11MOCK0")
      #expect(model.menuBarLevel == 76)
    }
  }

  @Test func listFollowsTheReadings() async throws {
    try await withDefaults("list") { defaults in
      let api = MockAPI(), model = account(api, defaults: defaults)
      let form = form(model)
      #expect(form.deviceBoxes.isEmpty && form.devicesNote.stringValue.hasPrefix("Your devices appear here"))
      let empty = form.window.frame.height
      await model.refresh()
      form.showDevices()
      #expect(form.deviceBoxes.count == 3 && form.window.frame.height > empty)
      // An unchanged list keeps its rows, and with them the keyboard focus.
      let first = form.deviceBoxes[0]
      await model.refresh()
      form.showDevices()
      #expect(form.deviceBoxes[0] === first)
      await api.addStation(20)
      await model.refresh()
      form.showDevices()
      #expect(form.deviceBoxes.count == 4)
    }
  }

  @Test func longListScrolls() async throws {
    try await withDefaults("long") { defaults in
      @MainActor func height(_ count: Int) async -> CGFloat {
        let model = account(MockAPI(levels: Array(repeating: (50, true), count: count)), defaults: defaults)
        await model.refresh()
        return form(model).window.frame.height
      }
      let nine = await height(9), ten = await height(10), three = await height(3)
      #expect(nine == ten && three < nine)
    }
  }
}

@MainActor
@Suite struct SettingsTests {
  func settings(_ model: AppModel, _ login: MockLoginItem? = nil) -> SettingsWindow {
    _ = NSApplication.shared
    let settings = SettingsWindow(model: model, loginItem: login ?? MockLoginItem())
    settings.reload()
    return settings
  }

  @Test func threeTabsHoldTheSettings() throws {
    let form = settings(account(MockAPI()))
    let toolbar = try #require(form.window.toolbar)
    #expect(toolbar.items.map(\.label) == ["General", "API", "Devices"])
    func shown(_ view: NSView) -> Bool { view.window === form.window }
    let places: [(NSView, String)] = [
      (form.enabled, "General"), (form.login, "General"), (form.percentage, "General"),
      (form.accessKey, "API"), (form.server, "API"), (form.forgetButton, "API"), (form.saveButton, "API"),
      (form.devicesNote, "Devices"),
    ]
    #expect(toolbar.selectedItemIdentifier?.rawValue == "General")
    form.accessKey.stringValue = "fake"
    for item in toolbar.items.reversed() {
      NSApp.sendAction(try #require(item.action), to: item.target, from: item)
      #expect(toolbar.selectedItemIdentifier == item.itemIdentifier)
      for (view, tab) in places { #expect(shown(view) == (tab == item.label), "\(tab) in \(item.label)") }
    }
    // Another tab does not drop what was typed.
    #expect(form.accessKey.stringValue == "fake")
  }

  /// The field still holds the keyboard when the tab changes.
  @Test func unfinishedTypingSurvivesAnotherTab() throws {
    let form = settings(account(MockAPI()))
    form.select(.api)
    for (field, text) in [(form.accessKey, "typed-access"), (form.secretKey, "typed-secret")] {
      #expect(form.window.makeFirstResponder(field))
      let editor = try #require(field.currentEditor() as? NSTextView)
      editor.insertText(text, replacementRange: editor.selectedRange())
      form.select(.devices)
      form.select(.api)
      #expect(field.stringValue == text)
    }
    #expect(form.saveButton.isEnabled)
    // Opening the window again starts with empty fields.
    form.reload()
    #expect(form.accessKey.stringValue.isEmpty && form.secretKey.stringValue.isEmpty && !form.saveButton.isEnabled)
  }

  @Test func percentageCanBeLeftOutOfTheMenuBar() async throws {
    try await withDefaults("percentage") { defaults in
      let model = account(MockAPI(), defaults: defaults)
      await model.refresh()
      let form = settings(model)
      #expect(model.showsPercentage && form.percentage.state == .on)
      form.percentage.performClick(nil)
      #expect(!model.showsPercentage)
      // The choice survives a restart, and the charge itself stays known.
      let next = account(MockAPI(), defaults: defaults)
      await next.refresh()
      #expect(!next.showsPercentage && next.menuBarLevel == 51)
      #expect(settings(next).percentage.state == .off)
    }
  }

  @Test func storedKeysAreNeverShown() {
    let form = settings(account(MockAPI()))
    #expect(form.window.title == "EcoPub Settings")
    #expect(form.accessKey.stringValue.isEmpty)
    #expect(form.secretKey.stringValue.isEmpty)
    #expect(form.secretKey.placeholderString == "••••••••••••")
    #expect(form.server.titleOfSelectedItem == "Global (api)")
    #expect(form.forgetButton.isEnabled)
    #expect(!form.saveButton.isEnabled)
  }

  @Test func emptyAccountHasNothingToForget() {
    let form = settings(AppModel(store: MemoryStore(), startPolling: false))
    #expect(!form.forgetButton.isEnabled)
    #expect(form.server.titleOfSelectedItem == "Europe (api-e)")
  }

  @Test func saveNeedsBothKeys() async {
    let store = MemoryStore()
    let form = settings(account(MockAPI(), store: store))
    form.accessKey.stringValue = "fake-access"
    form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(!form.saveButton.isEnabled)
    form.secretKey.stringValue = "fake-secret"
    form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    #expect(form.saveButton.isEnabled)
    form.saveButton.performClick(nil)
    #expect(await eventually { form.accessKey.stringValue.isEmpty })
    #expect(store.stored == .found(Credentials(accessKey: "fake-access", secretKey: "fake-secret", region: .europe)))
  }

  @Test func returnInAFieldSavesOnlyACompleteForm() throws {
    let store = MemoryStore()
    let form = settings(account(MockAPI(), store: store))
    let action = try #require(form.secretKey.action)
    form.accessKey.stringValue = "fake-access"
    form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    NSApp.sendAction(action, to: form.secretKey.target, from: form.secretKey)
    #expect(store.stored == .none)
    form.secretKey.stringValue = "fake-secret"
    form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
    NSApp.sendAction(action, to: form.secretKey.target, from: form.secretKey)
    #expect(store.stored != .none)
  }

  @Test func cancelDropsTheInput() {
    let form = settings(AppModel(store: MemoryStore(), startPolling: false))
    form.accessKey.stringValue = "fake"
    form.cancelButton.performClick(nil)
    #expect(form.accessKey.stringValue.isEmpty)
    #expect(form.cancelButton.keyEquivalent == "\u{1b}")
    #expect(form.saveButton.keyEquivalent.isEmpty)
  }

  @Test func launchAtLoginFollowsTheSystem() {
    let login = MockLoginItem()
    let form = settings(AppModel(store: MemoryStore(), startPolling: false), login)
    #expect(form.login.state == .off)
    form.login.performClick(nil)
    #expect(login.isEnabled)
    form.login.performClick(nil)
    #expect(!login.isEnabled)
  }

  @Test func refusedLoginItemKeepsTheCheckboxHonest() {
    struct Refused: Error {}
    let login = MockLoginItem()
    login.error = Refused()
    let form = settings(AppModel(store: MemoryStore(), startPolling: false), login)
    form.login.performClick(nil)
    #expect(form.login.state == .off)
    #expect(!form.loginNote.stringValue.isEmpty)
  }
}

@MainActor
@Suite struct StatusIconTests {
  private let scale = 20

  private func bitmap(_ image: NSImage) -> NSBitmapImageRep {
    let side = Int(image.size.width) * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = image.size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(origin: .zero, size: image.size))
    NSGraphicsContext.restoreGraphicsState()
    return rep
  }

  /// The box around the ink inside `area`, in points from the top left corner.
  private func ink(_ image: NSImage, in area: NSRect, above alpha: Double = 0.5) -> NSRect {
    let rep = bitmap(image)
    var box = NSRect.null
    for y in Int(area.minY) * scale..<Int(area.maxY) * scale {
      for x in Int(area.minX) * scale..<Int(area.maxX) * scale where rep.colorAt(x: x, y: y)!.alphaComponent > alpha {
        box = box.union(NSRect(x: x, y: y, width: 1, height: 1))
      }
    }
    let point = 1 / CGFloat(scale)
    return box.applying(CGAffineTransform(scaleX: point, y: point))
  }

  private func near(_ size: NSSize, _ width: Double, _ height: Double) -> Bool {
    abs(size.width - width) < 0.11 && abs(size.height - height) < 0.11
  }

  private let whole = NSRect(x: 0, y: 0, width: 22, height: 22)
  private let states: [StatusIcon.State] = [.off, .noKey] + [false, true].flatMap { off in
    [.noData(outletOff: off)] + [0, 9, 73, 100].flatMap { level in
      [false, true].map { .charge(level, isCharging: $0, outletOff: off) }
    }
  }

  @Test func everyStateIs22Points() {
    for state in states {
      let image = StatusIcon.image(state)
      #expect(image.size == NSSize(width: 22, height: 22))
      let box = ink(image, in: whole, above: 0.2)
      #expect(box.minX > 0 && box.maxX < 22 && box.minY >= 0 && box.maxY < 22, "\(state): \(box)")
    }
  }

  /// The boxes of the approved pictures: the barrel, and the charging one with its open sides.
  @Test func outlinesMatchTheDesign() {
    #expect(near(ink(StatusIcon.image(.noKey), in: whole).size, 20.45, 21.43))
    #expect(near(ink(StatusIcon.image(.charge(100, isCharging: false, outletOff: false)), in: whole).size, 20.45, 21.43))
    #expect(near(ink(StatusIcon.image(.charge(100, isCharging: true, outletOff: false)), in: whole).size, 19.9, 21.43))
    // EF
    #expect(near(ink(StatusIcon.image(.noKey), in: NSRect(x: 4, y: 8, width: 14, height: 10)).size, 13.77, 8))
  }

  /// The sides are open only while the shown battery charges and no outlet is off.
  @Test func onlyChargingOpensTheSides() {
    for state in states {
      let image = StatusIcon.image(state)
      let gaps = [8.0, 15.0].map { y in ink(image, in: NSRect(x: 0, y: y, width: 3, height: 1), above: 0.2).isNull }
      let isOpen = if case .charge(_, isCharging: true, outletOff: false) = state { true } else { false }
      #expect(gaps == [isOpen, isOpen], "\(state)")
    }
  }

  /// Every number has the height of the approved 100% and stays between the sides.
  @Test func everyNumberFits() {
    for level in 0...100 {
      let box = StatusIconOutline.reading(level, bolt: false).boundingBoxOfPath
      // 1, 4 and 7 are flat, the others are a little rounder than the line.
      #expect(abs(box.height - 4.66) < 0.07 && abs(box.minY - 9.93) < 0.05, "\(level): \(box)")
      #expect(box.minX > 2.9 && box.maxX < 19.1 && abs(box.midX - 11) < 0.01, "\(level): \(box)")
      let charging = StatusIconOutline.reading(level, bolt: true).boundingBoxOfPath
      #expect(charging.minX > 1 && charging.maxX < 21 && abs(charging.midX - 11) < 0.01, "\(level): \(charging)")
      #expect(abs(charging.width - box.width - 3.885) < 0.01)
    }
  }

  @Test func noDataIsADashWithoutANumber() {
    let box = ink(StatusIcon.image(.noData(outletOff: false)), in: NSRect(x: 4, y: 8, width: 14, height: 9))
    #expect(near(box.size, 7, 1))
    #expect(near(ink(StatusIcon.image(.noData(outletOff: true)), in: NSRect(x: 4, y: 9, width: 14, height: 8)).size, 7, 1))
  }

  /// The warning has its own color for a light and a dark menu bar, and an exclamation mark.
  @Test func outletOffDiffersInColorAndForm() throws {
    func color(_ state: StatusIcon.State, _ name: NSAppearance.Name) throws -> NSColor {
      var rep: NSBitmapImageRep?
      let image = StatusIcon.image(state)
      try #require(NSAppearance(named: name)).performAsCurrentDrawingAppearance { rep = bitmap(image) }
      return try #require(rep?.colorAt(x: 11 * scale, y: 4 * scale))
    }
    for state in states {
      let warns = switch state {
        case .off, .noKey: false
        case .noData(let off), .charge(_, _, let off): off
      }
      #expect(StatusIcon.image(state).isTemplate == !warns)
      let mark = try color(state, .aqua)
      #expect((mark.alphaComponent > 0.5) == warns, "\(state)")
      guard warns else { continue }
      let dark = try color(state, .darkAqua)
      #expect(mark.redComponent < 0.85 && dark.redComponent > 0.95, "\(state): \(mark) \(dark)")
      #expect(mark.redComponent > mark.greenComponent + 0.3 && dark.redComponent > dark.greenComponent + 0.3)
    }
  }

  /// The same button and the same image, as when the menu bar turns dark behind a new desktop picture.
  @Test func warningFollowsTheMenuBar() throws {
    let button = NSButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    button.isBordered = false
    StatusIcon.apply(.noData(outletOff: true), to: button)
    func green(_ name: NSAppearance.Name) throws -> CGFloat {
      button.appearance = NSAppearance(named: name)
      let rep = try #require(button.bitmapImageRepForCachingDisplay(in: button.bounds))
      button.cacheDisplay(in: button.bounds, to: rep)
      let side = rep.pixelsWide / 22
      return try #require(rep.colorAt(x: 11 * side, y: 4 * side)).greenComponent
    }
    let light = try green(.vibrantLight), dark = try green(.vibrantDark)
    #expect(light < 0.3 && dark > 0.4, "\(light) \(dark)")
    #expect(try green(.vibrantLight) == light)
  }

  /// Without the percentage every known charge looks alike; the warning and the missing data still differ.
  @Test func logoReplacesThePercentage() throws {
    func picture(_ state: StatusIcon.State, _ shows: Bool = false) throws -> Data {
      try #require(bitmap(StatusIcon.image(state, showsPercentage: shows)).tiffRepresentation)
    }
    let logo = try picture(.noKey)
    for level in [0, 73, 100] {
      for charging in [false, true] {
        #expect(try picture(.charge(level, isCharging: charging, outletOff: false)) == logo)
      }
    }
    let warning = StatusIcon.State.charge(73, isCharging: true, outletOff: true)
    #expect(try picture(warning) != logo && picture(warning) != picture(warning, true))
    #expect(!StatusIcon.image(warning, showsPercentage: false).isTemplate)
    for state in [StatusIcon.State.off, .noData(outletOff: false), .noData(outletOff: true)] {
      #expect(try picture(state) == picture(state, true))
    }
    // The words keep the charge.
    let button = NSButton()
    StatusIcon.apply(.charge(73, isCharging: true, outletOff: false), showsPercentage: false, to: button)
    #expect(button.toolTip == "EcoPub, lowest battery 73%, charging" && button.accessibilityLabel() == button.toolTip)
  }

  @Test func switchedOffMarkIsGray() {
    let rep = bitmap(StatusIcon.image(.off))
    var strongest = 0.0
    for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide { strongest = max(strongest, rep.colorAt(x: x, y: y)!.alphaComponent) } }
    // Also where the rim crosses the outline.
    #expect(abs(strongest - 0.43) < 0.02)
  }

  @Test func wordsNameEveryState() {
    let button = NSButton()
    button.title = "old"
    let words: [(StatusIcon.State, String)] = [
      (.off, "EcoPub, off"),
      (.noKey, "EcoPub, API key not configured"),
      (.noData(outletOff: false), "EcoPub, battery level unavailable"),
      (.noData(outletOff: true), "EcoPub, battery level unavailable, an outlet is off"),
      (.charge(0, isCharging: false, outletOff: false), "EcoPub, lowest battery 0%"),
      (.charge(73, isCharging: true, outletOff: false), "EcoPub, lowest battery 73%, charging"),
      (.charge(73, isCharging: false, outletOff: true), "EcoPub, lowest battery 73%, an outlet is off"),
      (.charge(73, isCharging: true, outletOff: true), "EcoPub, lowest battery 73%, charging, an outlet is off"),
    ]
    for (state, text) in words {
      StatusIcon.apply(state, to: button)
      #expect(button.toolTip == text && button.accessibilityLabel() == text && button.image?.accessibilityDescription == text)
      // The number is inside the picture.
      #expect(button.title == "" && button.imagePosition == .imageOnly)
    }
  }
}
