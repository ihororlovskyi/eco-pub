import AppKit
import EcoFlowKit

/// Three tabs with grouped sections as in System Settings. Stored keys are never loaded back into the fields.
@MainActor
final class SettingsWindow: NSObject, NSTextFieldDelegate, NSToolbarDelegate {
  enum Tab: String, CaseIterable {
    case general = "General", api = "API", devices = "Devices"

    var symbol: String {
      switch self {
      case .general: "gearshape"
      case .api: "key"
      case .devices: "powerplug"
      }
    }
  }

  private static let width: CGFloat = 440
  private static let fieldWidth: CGFloat = 230
  private static let deviceRowHeight: CGFloat = 28
  private static let deviceListInset: CGFloat = 6
  /// A longer list scrolls; the half row shows that there is more.
  private static let visibleDeviceRows: CGFloat = 8.5

  private let model: AppModel
  private let loginItem: LoginItem

  let enabled = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  let login = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  let percentage = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  let accessKey = NSSecureTextField()
  let secretKey = NSSecureTextField()
  let server = NSPopUpButton(frame: .zero, pullsDown: false)
  private(set) lazy var forgetButton = Views.button("Forget keys", self, #selector(forget))
  private(set) lazy var cancelButton = Views.button("Cancel", self, #selector(cancel))
  private(set) lazy var saveButton = Views.button("Save", self, #selector(save))
  private(set) lazy var loginNote = Views.paragraph("", width: Self.width - 28, alignment: .left)
  private(set) lazy var keysNote = Views.paragraph("", width: Self.width - 28, alignment: .left)
  private(set) lazy var devicesNote = Views.paragraph("", width: Self.width - 28, alignment: .left)
  /// One checkbox for each device; its identifier is the serial number.
  private(set) var deviceBoxes: [NSButton] = []
  private let deviceList = FlippedStackView()
  private let deviceScroll = NSScrollView()
  private lazy var deviceHeight = deviceScroll.heightAnchor.constraint(equalToConstant: 0)
  private var listedDevices: [ListedDevice]?
  private var pages: [Tab: NSView] = [:]
  private(set) lazy var window: NSWindow = makeWindow()

  private struct ListedDevice: Equatable {
    let sn: String, name: String
  }

  init(model: AppModel, loginItem: LoginItem) {
    self.model = model
    self.loginItem = loginItem
    super.init()
  }

  func show() {
    if !window.isVisible { reload() }
    Views.present(window)
  }

  /// Discards unsaved input and reads the current state.
  func reload() {
    _ = window
    accessKey.stringValue = ""
    secretKey.stringValue = ""
    let placeholder = model.hasStoredKeys ? "••••••••••••" : ""
    accessKey.placeholderString = placeholder
    secretKey.placeholderString = placeholder
    server.selectItem(at: Region.allCases.firstIndex(of: model.storedRegion ?? .europe) ?? 0)
    forgetButton.isEnabled = model.hasStoredKeys
    keysNote.stringValue = "Create them at the EcoFlow Developer Platform, section Access Key. "
      + "They are stored in your login Keychain."
    keysNote.textColor = .secondaryLabelColor
    updateSave()
    showEnabled()
    percentage.state = model.showsPercentage ? .on : .off
    showDevices()
    reloadLogin()
    Views.fit(window)
  }

  /// Follows the readings. The rows are made again only when the devices change, so a refresh
  /// takes neither the focus nor the scroll position.
  func showDevices() {
    let devices = model.devices
    let listed = devices.map { ListedDevice(sn: $0.sn, name: $0.name) }
    if listed != listedDevices {
      listedDevices = listed
      deviceBoxes = devices.map { device in
        let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleDevice))
        box.identifier = NSUserInterfaceItemIdentifier(device.sn)
        box.setAccessibilityLabel("Show \(device.name)")
        return box
      }
      let rows = zip(devices, deviceBoxes).map { device, box in
        let name = Views.label(device.name)
        name.lineBreakMode = .byTruncatingTail
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return row(name, box, height: Self.deviceRowHeight)
      }
      deviceList.setViews(rows, in: .top)
      for row in rows { row.widthAnchor.constraint(equalTo: deviceList.widthAnchor).isActive = true }
      deviceHeight.constant = min(CGFloat(rows.count), Self.visibleDeviceRows) * Self.deviceRowHeight + Self.deviceListInset
      deviceScroll.isHidden = rows.isEmpty
      devicesNote.stringValue = rows.isEmpty
        ? "Your devices appear here after EcoPub has read them."
        : "A device switched off here is left out of the menu and of the charge in the menu bar."
      if isBuilt { Views.fit(window) }
    }
    for (device, box) in zip(devices, deviceBoxes) { box.state = model.isHidden(device) ? .off : .on }
  }

  @objc private func toggleDevice(_ sender: NSButton) {
    guard let sn = sender.identifier?.rawValue else { return }
    model.setHidden(sender.state == .off, sn: sn)
  }

  /// The menu can switch it too, also while this window is open.
  func showEnabled() { enabled.state = model.isEnabled ? .on : .off }

  @objc private func toggleEnabled() { model.setEnabled(enabled.state == .on) }

  @objc private func togglePercentage() { model.setShowsPercentage(percentage.state == .on) }

  private func reloadLogin(error: String? = nil) {
    login.state = loginItem.isEnabled || loginItem.needsApproval ? .on : .off
    let note = error ?? (loginItem.needsApproval ? "Allow EcoPub in System Settings, General, Login Items." : "")
    loginNote.stringValue = note
    loginNote.superview?.isHidden = note.isEmpty
  }

  func controlTextDidChange(_ notification: Notification) { updateSave() }

  private func updateSave() {
    saveButton.isEnabled = [accessKey, secretKey].allSatisfy {
      !$0.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  @objc private func toggleLogin() {
    do {
      try loginItem.set(login.state == .on)
      reloadLogin()
      if loginItem.needsApproval { loginItem.openSystemSettings() }
    } catch {
      reloadLogin(error: error.localizedDescription)
    }
    Views.fit(window)
  }

  private func showKeysError(_ message: String) {
    keysNote.stringValue = message
    keysNote.textColor = .systemRed
    Views.fit(window)
  }

  @objc private func save() {
    guard saveButton.isEnabled else { return }
    let region = Region.allCases[max(server.indexOfSelectedItem, 0)]
    if model.saveKeys(accessKey: accessKey.stringValue, secretKey: secretKey.stringValue, region: region) {
      reload()
      window.close()
    } else {
      showKeysError("Could not save the keys to Keychain.")
    }
  }

  @objc private func cancel() {
    reload()
    window.close()
  }

  @objc private func forget() {
    if model.forgetKeys() {
      reload()
    } else {
      showKeysError("Could not remove the keys from Keychain.")
    }
  }

  private var isBuilt = false

  func select(_ tab: Tab) {
    window.toolbar?.selectedItemIdentifier = .init(tab.rawValue)
    window.contentView = pages[tab]
    if tab == .api { window.makeFirstResponder(accessKey) }
    Views.fit(window)
  }

  @objc private func openTab(_ sender: NSToolbarItem) {
    if let tab = Tab(rawValue: sender.itemIdentifier.rawValue) { select(tab) }
  }

  private var tabs: [NSToolbarItem.Identifier] { Tab.allCases.map { .init($0.rawValue) } }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabs }
  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabs }
  func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { tabs }

  func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
               willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
    guard let tab = Tab(rawValue: identifier.rawValue) else { return nil }
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.label = tab.rawValue
    item.image = NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)
    item.target = self
    item.action = #selector(openTab)
    return item
  }

  private func makeWindow() -> NSWindow {
    let window = Views.window(title: "EcoPub Settings")
    deviceList.orientation = .vertical
    deviceList.spacing = 0
    deviceList.edgeInsets = NSEdgeInsets(top: Self.deviceListInset, left: 0, bottom: 0, right: 0)
    deviceList.translatesAutoresizingMaskIntoConstraints = false
    deviceScroll.drawsBackground = false
    deviceScroll.hasVerticalScroller = true
    deviceScroll.autohidesScrollers = true
    deviceScroll.documentView = deviceList
    NSLayoutConstraint.activate([
      deviceHeight,
      deviceList.topAnchor.constraint(equalTo: deviceScroll.contentView.topAnchor),
      deviceList.leadingAnchor.constraint(equalTo: deviceScroll.contentView.leadingAnchor),
      deviceList.widthAnchor.constraint(equalTo: deviceScroll.contentView.widthAnchor),
    ])
    enabled.target = self
    enabled.action = #selector(toggleEnabled)
    enabled.setAccessibilityLabel("Enabled")
    login.target = self
    login.action = #selector(toggleLogin)
    login.setAccessibilityLabel("Launch at Login")
    percentage.target = self
    percentage.action = #selector(togglePercentage)
    percentage.setAccessibilityLabel("Battery percentage in the menu bar")
    for (field, name) in [(accessKey, "Access key"), (secretKey, "Secret key")] {
      field.delegate = self
      // Return saves, without a default button that would turn blue.
      field.target = self
      field.action = #selector(save)
      field.cell?.sendsActionOnEndEditing = false
      field.setAccessibilityLabel(name)
      field.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
    }
    server.addItems(withTitles: Region.allCases.map(\.title))
    server.setAccessibilityLabel("Server")
    server.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
    cancelButton.keyEquivalent = "\u{1b}"

    let buttons = NSStackView(views: [forgetButton, NSView(), cancelButton, saveButton])
    pages[.general] = page([
      section(nil, [
        row(Views.label("Enabled"), enabled),
        row(Views.label("Launch at Login"), login),
        note(loginNote),
        row(Views.label("Battery percentage in the menu bar"), percentage),
      ]),
    ])
    pages[.devices] = page([section("Devices in the menu", [deviceScroll, note(devicesNote)])])
    pages[.api] = page([
      section("EcoFlow developer keys", [
        row(Views.label("Access key"), accessKey),
        row(Views.label("Secret key"), secretKey),
        row(Views.label("Server"), server),
        note(keysNote),
      ]),
      buttons,
    ])
    let toolbar = NSToolbar(identifier: "settings")
    toolbar.delegate = self
    toolbar.displayMode = .iconAndLabel
    toolbar.allowsUserCustomization = false
    window.toolbar = toolbar
    window.toolbarStyle = .preference
    toolbar.selectedItemIdentifier = .init(Tab.general.rawValue)
    window.contentView = pages[.general]
    isBuilt = true
    return window
  }

  private func page(_ views: [NSView]) -> NSView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 16
    stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 20, right: 20)
    for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalToConstant: Self.width).isActive = true }
    return stack
  }

  private func row(_ leading: NSView, _ trailing: NSView, height: CGFloat = 44) -> NSView {
    let row = NSStackView(views: [leading, NSView(), trailing])
    row.alignment = .centerY
    row.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
    row.heightAnchor.constraint(greaterThanOrEqualToConstant: height).isActive = true
    return row
  }

  private func note(_ text: NSTextField) -> NSView {
    let row = NSStackView(views: [text])
    row.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
    return row
  }

  private func section(_ header: String?, _ rows: [NSView]) -> NSView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.spacing = 0
    for (index, row) in rows.enumerated() {
      // A hidden note or list keeps no separator beside it.
      if index > 0, row !== loginNote.superview, row !== devicesNote.superview {
        let line = Views.separator(width: Self.width - 28)
        stack.addArrangedSubview(line)
      }
      stack.addArrangedSubview(row)
      row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    let card = NSBox()
    card.boxType = .custom
    card.cornerRadius = 10
    card.borderWidth = 1
    card.borderColor = .separatorColor
    card.fillColor = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.05) : .white
    }
    card.contentViewMargins = .zero
    let content = NSView()
    card.contentView = content
    stack.translatesAutoresizingMaskIntoConstraints = false
    content.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    guard let header else { return card }
    let group = NSStackView(views: [Views.label(header, bold: true), card])
    group.orientation = .vertical
    group.alignment = .leading
    group.spacing = 8
    card.widthAnchor.constraint(equalTo: group.widthAnchor).isActive = true
    return group
  }
}

/// The document of a scroll view that starts at its top.
private final class FlippedStackView: NSStackView {
  override var isFlipped: Bool { true }
}
