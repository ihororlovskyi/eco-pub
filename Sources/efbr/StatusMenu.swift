import AppKit
import EcoFlowKit

/// The status item menu: About, the devices, Settings and Check for Updates, Quit.
@MainActor
@Observable
final class StatusMenu: NSObject, NSMenuDelegate {
  struct Actions {
    var about: () -> Void = {}
    var settings: () -> Void = {}
    var updates: () -> Void = {}
    var quit: () -> Void = {}
  }

  let menu = NSMenu()
  let versionLabel = MenuVersionLabel(labelWithString: "")
  @ObservationIgnored private(set) var aboutItem = NSMenuItem()
  @ObservationIgnored private var isOpen = false
  /// Observed like the model, so closing the submenu makes the menu again with the latest readings.
  private var openSubmenu: NSMenu?
  private let model: AppModel
  private let versionTag: String?
  private let actions: Actions

  init(model: AppModel, versionTag: String?, actions: Actions = Actions()) {
    self.model = model
    self.versionTag = versionTag
    self.actions = actions
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
    versionLabel.stringValue = versionTag ?? ""
    versionLabel.font = .menuFont(ofSize: 0)
    versionLabel.textColor = .tertiaryLabelColor
    versionLabel.setAccessibilityElement(false)
    versionLabel.sizeToFit()
  }

  func rebuild() {
    // New items would close the submenu under the pointer.
    guard openSubmenu == nil else { return }
    menu.removeAllItems()
    aboutItem = makeAboutItem()
    menu.addItem(aboutItem)
    menu.addItem(.separator())
    let enabled = item("Enabled", #selector(toggleEnabled))
    enabled.state = model.isEnabled ? .on : .off
    menu.addItem(enabled)
    menu.addItem(.separator())
    if model.isEnabled { addDevices() }
    menu.addItem(item("Settings…", #selector(settings), key: ","))
    menu.addItem(item("Check for Updates…", #selector(updates)))
    menu.addItem(.separator())
    menu.addItem(item("Quit EcoPub", #selector(quit), key: "q"))
    menu.minimumWidth = max(MenuRowView.minimumWidth, aboutWidth)
    if isOpen { placeVersionAfterLayout() }
  }

  private func addDevices() {
    menu.addItem(headerItem())
    if model.isDemo { menu.addItem(noteItem("Sample devices. Add your keys in Settings…")) }
    menu.addItem(.separator())
    if model.devices.isEmpty {
      menu.addItem(noteItem(model.isLoading ? "Loading…" : "No devices"))
    }
    let visible = model.visibleDevices
    if visible.isEmpty, !model.devices.isEmpty {
      menu.addItem(noteItem("All devices are hidden. Choose them in Settings…"))
    }
    for (index, device) in visible.enumerated() {
      menu.addItem(deviceItem(device, hasDivider: index > 0))
      if let limit = device.chargeLimit { menu.addItem(chargeLimitItem(device, limit: limit)) }
    }
    if let error = model.lastError { menu.addItem(noteItem(error, color: .systemRed)) }
    menu.addItem(.separator())
  }

  private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.target = self
    return item
  }

  /// One native item. A tab in its title cannot reach the right edge, because the menu adds
  /// the shortcut column after the widest title, so the version is laid over the open menu.
  private func makeAboutItem() -> NSMenuItem {
    let item = item("About EcoPub", #selector(about))
    if let versionTag { item.setAccessibilityLabel("\(item.title) \(versionTag)") }
    return item
  }

  /// Room for the title, a gap and the version.
  private var aboutWidth: CGFloat {
    guard versionTag != nil else { return 0 }
    let title = ("About EcoPub" as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width
    return (MenuRowView.inset + title + 24 + versionLabel.frame.width + MenuRowView.trailingInset).rounded(.up)
  }

  /// Puts the version at the right of the About row, where the shortcuts end.
  func placeVersion(in content: NSView, row: NSRect) {
    guard versionTag != nil else { return }
    // The label pads its text by 2 pt.
    versionLabel.setFrameOrigin(NSPoint(x: row.maxX - MenuRowView.trailingInset + 2 - versionLabel.frame.width,
                                        y: (row.midY - versionLabel.frame.height / 2).rounded(.down)))
    versionLabel.textColor = aboutItem.isHighlighted ? .selectedMenuItemTextColor : .tertiaryLabelColor
    content.addSubview(versionLabel)
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    guard menu === self.menu, !isOpen else { return }
    // A row stretched by the last open menu would widen the next one.
    for case let row as MenuRowView in menu.items.map(\.view) { row.setFrameSize(row.askedSize) }
  }

  func menuWillOpen(_ menu: NSMenu) {
    guard menu === self.menu else {
      openSubmenu = menu
      return
    }
    isOpen = true
    placeVersionAfterLayout()
  }

  func menuDidClose(_ menu: NSMenu) {
    // Another submenu can open before this one has closed.
    if openSubmenu != nil, menu === openSubmenu || menu === self.menu { openSubmenu = nil }
    guard menu === self.menu else { return }
    isOpen = false
    versionLabel.removeFromSuperview()
  }

  func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
    versionLabel.textColor = item === aboutItem ? .selectedMenuItemTextColor : .tertiaryLabelColor
  }

  /// AppKit lays the popup out after `menuWillOpen`, so this waits for menu tracking.
  private func placeVersionAfterLayout() {
    RunLoop.main.perform(inModes: [.eventTracking]) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.isOpen else { return }
        let about = self.aboutItem.accessibilityFrame()
        // Switched off, the menu has no custom row that would lead to its window.
        guard let window = NSApp.windows.first(where: { $0.level == .popUpMenu && $0.isVisible && $0.frame.intersects(about) }),
              let content = window.contentView else { return }
        let row = content.convert(window.convertFromScreen(about), from: nil)
        if row.intersects(content.bounds) { self.placeVersion(in: content, row: row) }
      }
    }
  }

  private func viewItem(_ view: NSView, enabled: Bool = false) -> NSMenuItem {
    let item = NSMenuItem()
    item.view = view
    item.isEnabled = enabled
    return item
  }

  private func headerItem() -> NSMenuItem {
    var views: [NSView] = [Views.label("EcoFlow", size: 13, bold: true)]
    if model.isDemo { views.append(demoBadge()) }
    views.append(spacer())
    if let updated = model.lastUpdated {
      let time = updated.formatted(date: .omitted, time: .shortened)
      views.append(Views.label("Updated \(time)", size: 11, color: .secondaryLabelColor))
    }
    let refresh = NSButton(
      image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh") ?? NSImage(),
      target: self, action: #selector(refresh))
    refresh.isBordered = false
    refresh.toolTip = "Refresh"
    refresh.setAccessibilityLabel("Refresh")
    refresh.isEnabled = !model.isLoading
    views.append(refresh)
    let item = viewItem(MenuRowView(views: views), enabled: true)
    item.title = "Refresh"
    item.target = self
    item.action = #selector(self.refresh)
    return item
  }

  private func noteItem(_ text: String, color: NSColor = .secondaryLabelColor) -> NSMenuItem {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: 11)
    label.textColor = color
    label.isSelectable = false
    let width = MenuRowView.minimumWidth - MenuRowView.inset - MenuRowView.trailingInset
    label.preferredMaxLayoutWidth = width
    label.widthAnchor.constraint(equalToConstant: width).isActive = true
    return viewItem(MenuRowView(views: [label], height: max(20, label.intrinsicContentSize.height + 6)))
  }

  private func demoBadge() -> NSView {
    let label = Views.label("DEMO", size: 10, bold: true)
    let badge = NSBox()
    badge.boxType = .custom
    badge.borderWidth = 0
    badge.cornerRadius = 7
    badge.fillColor = .systemOrange.withAlphaComponent(0.25)
    label.translatesAutoresizingMaskIntoConstraints = false
    badge.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
      badge.widthAnchor.constraint(equalTo: label.widthAnchor, constant: 8),
      badge.heightAnchor.constraint(equalToConstant: 15),
    ])
    return badge
  }

  /// The line under the name of a device. The power of an outlet is on its button.
  static func reading(for device: DeviceSnapshot) -> String {
    if device.kind == .smartPlug { return "Smart plug" }
    let parts = [(device.charge, "%"), (device.inputWatts, " W in"), (device.outputWatts, " W out")]
    return parts.compactMap { value, unit in value.map { "\(Int($0.rounded()))\(unit)" } }.joined(separator: " · ")
  }

  static func problem(of device: DeviceSnapshot) -> String? {
    guard device.online else { return "offline" }
    if device.isUnsupported { return "not available in API" }
    return device.readFailed || (device.kind == .powerStation && device.batteryPercent == nil) ? "no data" : nil
  }

  private static func image(for device: DeviceSnapshot) -> NSImage? {
    if device.kind == .smartPlug { return image("powerplug") }
    guard let charge = device.charge, let battery = image(symbol(charge: charge), size: 13) else { return nil }
    return device.chargesItself ? charging(battery) : battery
  }

  private static func image(_ symbol: String, size: CGFloat = 11) -> NSImage? {
    NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: size, weight: .regular))
  }

  /// The battery with a bolt inside, as in the menu bar of macOS: the system has such a symbol only for a
  /// full battery.
  private static func charging(_ battery: NSImage) -> NSImage {
    guard let bolt = image("bolt.fill", size: 10) else { return battery }
    let size = NSSize(width: battery.size.width, height: max(battery.size.height, bolt.size.height + 2))
    let image = NSImage(size: size, flipped: false) { _ in
      battery.draw(in: NSRect(x: 0, y: (size.height - battery.size.height) / 2, width: battery.size.width, height: battery.size.height))
      // The contact at the right end is no part of the body.
      let place = NSRect(x: (size.width - 2 - bolt.size.width) / 2, y: (size.height - bolt.size.height) / 2,
                         width: bolt.size.width, height: bolt.size.height)
      // A gap around the bolt keeps it apart from the charge.
      for angle in stride(from: 0, to: 2 * Double.pi, by: .pi / 8) {
        bolt.draw(in: place.offsetBy(dx: 0.8 * cos(angle), dy: 0.8 * sin(angle)), from: .zero, operation: .destinationOut, fraction: 1)
      }
      bolt.draw(in: place)
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "charging"
    return image
  }

  private static func symbol(charge battery: Double) -> String {
    switch battery {
    case ..<13: return "battery.0percent"
    case ..<38: return "battery.25percent"
    case ..<63: return "battery.50percent"
    case ..<88: return "battery.75percent"
    default: return "battery.100percent"
    }
  }

  /// A name with its readings under it.
  private func textStack(_ title: String, image: NSImage?, reading: String, problem: String? = nil) -> NSStackView {
    let name = Views.label(title, size: 13)
    name.font = .systemFont(ofSize: 13, weight: .medium)
    name.lineBreakMode = .byTruncatingTail
    // A long name is cut off instead of widening the whole menu.
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    name.widthAnchor.constraint(lessThanOrEqualToConstant: 170).isActive = true

    var details: [NSView] = []
    if let image {
      let view = NSImageView(image: image)
      view.contentTintColor = .secondaryLabelColor
      details.append(view)
    }
    if !reading.isEmpty { details.append(Views.label(reading, size: 11, color: .secondaryLabelColor)) }
    if let problem { details.append(Views.label(problem, size: 11, color: .systemOrange)) }
    let line = NSStackView(views: details)
    line.spacing = 4
    let text = NSStackView(views: details.isEmpty ? [name] : [name, line])
    text.orientation = .vertical
    text.alignment = .leading
    text.spacing = 2
    return text
  }

  /// What a choice of the submenu was drawn from, like `OutletClick`.
  private struct LimitClick {
    let device: DeviceSnapshot
    let watts: Int
    let account: Int
  }

  private func chargeLimitItem(_ device: DeviceSnapshot, limit: Int) -> NSMenuItem {
    let pending = model.pendingChargeLimit(device)
    let submenu = NSMenu()
    submenu.autoenablesItems = false
    submenu.delegate = self
    let isEnabled = device.online && !model.refreshFailed && pending == nil
    // A limit set in the EcoFlow app can lie between the steps.
    for watts in Set(stride(from: 200, through: 1200, by: 200)).union([limit]).sorted() {
      let choice = item("\(watts) W", #selector(limitChosen(_:)))
      choice.state = watts == limit ? .on : .off
      choice.isEnabled = isEnabled
      choice.representedObject = LimitClick(device: device, watts: watts, account: model.account)
      submenu.addItem(choice)
    }
    let value = pending.flatMap { $0 == limit ? nil : "setting \($0) W…" } ?? "\(limit) W"
    let parent = NSMenuItem(title: "AC charging limit: \(value)", action: nil, keyEquivalent: "")
    parent.submenu = submenu
    parent.isEnabled = isEnabled
    return parent
  }

  private func deviceItem(_ device: DeviceSnapshot, hasDivider: Bool) -> NSMenuItem {
    let text = textStack(device.name, image: Self.image(for: device), reading: Self.reading(for: device),
                         problem: Self.problem(of: device))
    text.alphaValue = device.online ? 1 : 0.55

    let buttons = device.outlets.map { outlet in
      let button = OutletButton(click: OutletClick(device: device, outlet: outlet, account: model.account),
                                target: self, action: #selector(outletClicked(_:)))
      button.isEnabled = device.online && !model.refreshFailed && !model.isPending(device, outlet)
      return button
    }
    // No action on the row itself: a click beside a button must not switch anything.
    let item = viewItem(DeviceRowView(views: [text], buttons: buttons, hasDivider: hasDivider),
                        enabled: buttons.contains(where: \.isEnabled))
    // A title would widen the menu to the full name, also behind a custom view.
    item.setAccessibilityLabel(device.name)
    return item
  }

  @objc private func outletClicked(_ sender: OutletButton) {
    let click = sender.click
    Task { await model.toggle(click.device, click.outlet, account: click.account) }
  }

  @objc private func limitChosen(_ sender: NSMenuItem) {
    guard let click = sender.representedObject as? LimitClick else { return }
    Task { await model.setChargeLimit(click.device, watts: click.watts, account: click.account) }
  }

  @objc private func toggleEnabled() { model.setEnabled(!model.isEnabled) }
  @objc private func refresh() { Task { await model.refresh() } }
  @objc private func about() { actions.about() }
  @objc private func settings() { actions.settings() }
  @objc private func updates() { actions.updates() }
  @objc private func quit() { actions.quit() }
}
