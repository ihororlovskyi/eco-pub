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
    // The charge belongs to the whole system, so the row of one battery does not show it.
    #expect(StatusMenu.reading(for: device).isEmpty)
    #expect(StatusMenu.problem(of: device) == nil)
    var station = DeviceSnapshot(sn: "R331", name: "b", online: true, kind: .powerStation, batteryPercent: 99, outlets: [])
    #expect(StatusMenu.reading(for: station) == "99%")
    station.outputWatts = 92
    #expect(StatusMenu.reading(for: station) == "99% · 92 W out")
    station.inputWatts = 123
    #expect(StatusMenu.reading(for: station) == "99% · 123 W in · 92 W out")
    station.inputWatts = nil
    let system = StreamSystem(id: "BK11", batteryPercent: 77, inputWatts: 4279.3, outputWatts: 366)
    #expect(StatusMenu.reading(for: system) == "77% · 4279 W in · 366 W out")
    device.inputWatts = 2138.4
    #expect(StatusMenu.reading(for: device) == "2138 W in")
    station.batteryPercent = nil
    #expect(StatusMenu.reading(for: station) == "92 W out" && StatusMenu.problem(of: station) == "no data")
    device.isUnsupported = true
    #expect(StatusMenu.problem(of: device) == "not available in API")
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
      #expect(notes.contains { $0.stringValue.hasPrefix("All devices are hidden") })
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
  private func ink(_ image: NSImage, in area: NSRect) -> NSRect {
    let rep = bitmap(image)
    var box = NSRect.null
    for y in Int(area.minY) * scale..<Int(area.maxY) * scale {
      for x in Int(area.minX) * scale..<Int(area.maxX) * scale where rep.colorAt(x: x, y: y)!.alphaComponent > 0.5 {
        box = box.union(NSRect(x: x, y: y, width: 1, height: 1))
      }
    }
    let point = 1 / CGFloat(scale)
    return box.applying(CGAffineTransform(scaleX: point, y: point))
  }

  private func near(_ size: NSSize, _ width: Double, _ height: Double) -> Bool {
    abs(size.width - width) < 0.11 && abs(size.height - height) < 0.11
  }

  @Test(arguments: [nil, 0, 50, 100]) func markMatchesTheDesign(_ level: Int?) {
    let image = StatusIcon.image(level: level)
    #expect(image.isTemplate)
    #expect(near(ink(image, in: NSRect(x: 0, y: 0, width: 22, height: 22)).size, 22, 22))
    #expect(near(ink(image, in: NSRect(x: 4, y: 8, width: 7, height: 9)).size, 6.37, 8))
    #expect(near(ink(image, in: NSRect(x: 11, y: 8, width: 7, height: 9)).size, 6.37, 8))
  }

  /// Seven rivets on each side, lighter than the mark and in the gray of the mark while off.
  @Test(arguments: [(true, 0.55), (false, 0.43)]) func rivets(_ isEnabled: Bool, _ alpha: Double) {
    let rep = bitmap(StatusIcon.image(level: nil, isEnabled: isEnabled))
    for y in [3.054, 5.78, 8.7, 11.691, 14.666, 17.535, 20.196] {
      let row = Int(y * Double(scale))
      for side in [Array(0..<rep.pixelsWide / 2), Array((rep.pixelsWide / 2..<rep.pixelsWide).reversed())] {
        // The first ink from the edge is the rivet; go to its middle.
        let edge = side.firstIndex { rep.colorAt(x: $0, y: row)!.alphaComponent > 0.3 } ?? 0
        #expect(abs(rep.colorAt(x: side[edge + scale / 2], y: row)!.alphaComponent - alpha) < 0.02)
      }
    }
  }

  @Test func switchedOffMarkIsGray() {
    let button = NSButton()
    StatusIcon.apply(level: nil, isEnabled: false, to: button)
    #expect(button.title == "" && button.toolTip == "EcoPub, off")
    let image = StatusIcon.image(level: nil, isEnabled: false)
    #expect(image.isTemplate)
    let rep = bitmap(image)
    var strongest = 0.0
    for y in 0..<rep.pixelsHigh { for x in 0..<rep.pixelsWide { strongest = max(strongest, rep.colorAt(x: x, y: y)!.alphaComponent) } }
    // Also where the rim crosses the outline.
    #expect(abs(strongest - 0.43) < 0.02)
  }

  @Test func switchingOffAndOnRestoresTheCharge() {
    let button = NSButton()
    func state(_ level: Int?, _ isEnabled: Bool) -> [String?] {
      StatusIcon.apply(level: level, isEnabled: isEnabled, to: button)
      #expect(button.toolTip == button.accessibilityLabel())
      #expect(button.imagePosition == (button.title.isEmpty ? .imageOnly : .imageLeading))
      return [button.title, button.toolTip]
    }
    #expect(state(51, true) == ["51%", "EcoPub, lowest battery 51%"])
    // Off hides the number even when a reading is still there.
    #expect(state(51, false) == ["", "EcoPub, off"])
    #expect(state(nil, true) == ["", "EcoPub, battery level unavailable"])
    #expect(state(0, true) == ["0%", "EcoPub, lowest battery 0%"])
    #expect(state(0, false) == ["", "EcoPub, off"])
    #expect(state(51, true) == ["51%", "EcoPub, lowest battery 51%"])
  }

  @Test func unavailableIsNotZero() {
    let button = NSButton()
    StatusIcon.apply(level: nil, to: button)
    #expect(button.title == "")
    #expect(button.imagePosition == .imageOnly)
    #expect(button.toolTip == "EcoPub, battery level unavailable")
    #expect(button.accessibilityLabel() == "EcoPub, battery level unavailable")
    StatusIcon.apply(level: 0, to: button)
    #expect(button.title == "0%")
    #expect(button.imagePosition == .imageLeading)
    #expect(button.toolTip == "EcoPub, lowest battery 0%")
    #expect(button.accessibilityLabel() == "EcoPub, lowest battery 0%")
  }
}
