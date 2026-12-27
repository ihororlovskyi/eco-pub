import AppKit
import EcoFlowKit

/// Custom menu rows. NSMenu stretches them to its real width; they draw their own highlight.
class MenuRowView: NSView {
  /// The narrowest menu; the content of the other rows decides beyond that.
  static let minimumWidth: CGFloat = 350
  /// NSMenu adds the checkmark column to the width a row asks for, then stretches the row over it.
  static let checkmarkColumn: CGFloat = 10
  /// The checkmark of Enabled moves the native titles from 14 to 24 pt.
  static let inset: CGFloat = 24
  /// Puts text, switches and buttons where the menu ends its shortcuts.
  static let trailingInset: CGFloat = 13

  /// The size before an open menu stretched the row.
  private(set) var askedSize = NSSize.zero

  init(views: [NSView], height: CGFloat = 24) {
    super.init(frame: .zero)
    let stack = NSStackView(views: views)
    stack.alignment = .centerY
    stack.spacing = 6
    stack.translatesAutoresizingMaskIntoConstraints = false
    let natural = stack.fittingSize.width + Self.inset + Self.trailingInset
    askedSize = NSSize(width: max(Self.minimumWidth, natural.rounded(.up)) - Self.checkmarkColumn, height: height)
    frame = NSRect(origin: .zero, size: askedSize)
    autoresizingMask = [.width]
    addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
      stack.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
  }

  /// The arranged views, so a row can get one more after it was built.
  var stack: NSStackView? { subviews.first as? NSStackView }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    guard let item = enclosingMenuItem, item.isHighlighted, item.isEnabled, item.action != nil else { return }
    NSColor.unemphasizedSelectedContentBackgroundColor.setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 1), xRadius: 4, yRadius: 4).fill()
  }
}

/// Flexible space between the two ends of a row.
@MainActor
func spacer() -> NSView {
  let view = NSView()
  view.widthAnchor.constraint(greaterThanOrEqualToConstant: 8).isActive = true
  view.setContentHuggingPriority(.init(1), for: .horizontal)
  view.setContentCompressionResistancePriority(.init(1), for: .horizontal)
  return view
}

/// What a row was drawn from: a click means this state and this account, not a later one.
struct OutletClick {
  let device: DeviceSnapshot
  let outlet: Outlet
  let account: Int
}

/// A device with a button for each of its outlets.
final class DeviceRowView: MenuRowView {
  let buttons: [OutletButton]
  /// The line above every device but the first.
  private let hasDivider: Bool

  init(views: [NSView], buttons: [OutletButton], hasDivider: Bool) {
    self.buttons = buttons
    self.hasDivider = hasDivider
    super.init(views: views + [spacer()] + buttons, height: 46)
    stack?.spacing = 8
  }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    guard hasDivider else { return }
    NSColor.separatorColor.setFill()
    NSRect(x: Self.inset, y: bounds.maxY - 1, width: bounds.width - Self.inset - Self.trailingInset, height: 1).fill()
  }
}

/// One-click outlet switch: name, on or off, and the power it draws. Green means on.
final class OutletButton: NSButton {
  static let size = NSSize(width: 56, height: 32)
  let click: OutletClick

  init(click: OutletClick, target: AnyObject, action: Selector) {
    self.click = click
    super.init(frame: NSRect(origin: .zero, size: Self.size))
    self.target = target
    self.action = action
    isBordered = false
    let outlet = click.outlet
    title = outlet.id == .plug ? (outlet.isOn ? "On" : "Off") : outlet.id.title
    toolTip = "\(outlet.id.title): turn \(outlet.isOn ? "off" : "on")"
    setAccessibilityLabel("\(click.device.name) \(outlet.id.title) \(outlet.isOn ? "on" : "off")")
    widthAnchor.constraint(equalToConstant: Self.size.width).isActive = true
    heightAnchor.constraint(equalToConstant: Self.size.height).isActive = true
  }

  required init?(coder: NSCoder) { nil }

  var detail: String {
    guard click.outlet.isOn else { return "off" }
    return click.outlet.watts.map { "\(Int($0.rounded())) W" } ?? "on"
  }

  override func draw(_ dirtyRect: NSRect) {
    let alpha: CGFloat = isEnabled ? 1 : 0.45
    let isOn = click.outlet.isOn
    let fill: NSColor = isOn ? .systemGreen : .secondaryLabelColor.withAlphaComponent(0.18)
    fill.withAlphaComponent(fill.alphaComponent * alpha).setFill()
    let shape = NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7)
    shape.fill()
    if isHighlighted {
      NSColor.black.withAlphaComponent(0.15).setFill()
      shape.fill()
    }

    let ink = (isOn ? NSColor.white : .labelColor).withAlphaComponent(alpha)
    let name = NSAttributedString(string: title, attributes: [
      .font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: ink,
    ])
    let power = NSAttributedString(string: detail, attributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular),
      .foregroundColor: ink.withAlphaComponent(0.85 * alpha),
    ])
    let symbol = NSImage(systemSymbolName: "power", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 9, weight: .bold).applying(.init(paletteColors: [ink]))) ?? NSImage()
    let nameSize = name.size(), powerSize = power.size()
    let left = (bounds.width - symbol.size.width - 3 - nameSize.width) / 2
    let top = (bounds.height - nameSize.height - powerSize.height) / 2
    symbol.draw(in: NSRect(x: left, y: top + (nameSize.height - symbol.size.height) / 2,
                           width: symbol.size.width, height: symbol.size.height),
                from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    name.draw(at: NSPoint(x: left + symbol.size.width + 3, y: top))
    power.draw(at: NSPoint(x: (bounds.width - powerSize.width) / 2, y: top + nameSize.height))
  }
}

/// The version over the native About item, which keeps the whole row and its click.
final class MenuVersionLabel: NSTextField {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
