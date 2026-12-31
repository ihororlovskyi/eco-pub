import AppKit

/// The menu bar mark: a barrel with EF and seven rivets along each side, 22 x 22 pt, drawn to the
/// approved outline.
enum StatusIcon {
  static let size = NSSize(width: 22, height: 22)

  /// The charge is only in the title: the mark is the same for every level. It is gray while the
  /// app is switched off: #919191 on white, #6c6c6c on black. It is red while an outlet is off.
  static func image(level: Int?, isEnabled: Bool = true, outletOff: Bool = false) -> NSImage {
    let isRed = isEnabled && outletOff
    let ink: NSColor = isRed ? .systemRed : .black
    // Coordinates match the SVG of the design: origin at the top left.
    let image = NSImage(size: size, flipped: true) { rect in
      let context = NSGraphicsContext.current?.cgContext
      // One layer, so the strokes do not add up where they cross.
      context?.setAlpha(isEnabled ? 1 : 0.43)
      context?.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
      defer { context?.endTransparencyLayer() }
      // The left half; the right one mirrors it.
      let half = NSBezierPath()
      half.move(to: NSPoint(x: 11, y: 0.5))
      half.curve(to: NSPoint(x: 4.442, y: 2.038), controlPoint1: NSPoint(x: 9.201, y: 0.487), controlPoint2: NSPoint(x: 5.854, y: 0.801))
      half.curve(to: NSPoint(x: 3.751, y: 3.194), controlPoint1: NSPoint(x: 4.123, y: 2.326), controlPoint2: NSPoint(x: 3.991, y: 2.834))
      half.curve(to: NSPoint(x: 1.589, y: 11.053), controlPoint1: NSPoint(x: 2.225, y: 5.524), controlPoint2: NSPoint(x: 1.588, y: 8.29))
      half.curve(to: NSPoint(x: 3.991, y: 19.583), controlPoint1: NSPoint(x: 1.588, y: 14.09), controlPoint2: NSPoint(x: 2.349, y: 17.016))
      half.curve(to: NSPoint(x: 4.26, y: 19.944), controlPoint1: NSPoint(x: 4.063, y: 19.684), controlPoint2: NSPoint(x: 4.163, y: 19.881))
      half.curve(to: NSPoint(x: 11, y: 21.5), controlPoint1: NSPoint(x: 6.034, y: 21.113), controlPoint2: NSPoint(x: 8.914, y: 21.504))
      let mirror = AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: size.width, tY: 0)
      let outline = NSBezierPath()
      outline.append(half)
      half.transform(using: mirror)
      outline.append(half)
      outline.move(to: NSPoint(x: 3.923, y: 3.046))
      outline.curve(to: NSPoint(x: 18.077, y: 3.046), controlPoint1: NSPoint(x: 4.067, y: 6.432), controlPoint2: NSPoint(x: 17.933, y: 6.432))
      outline.lineWidth = 1

      func bars(_ tops: CGFloat...) -> NSBezierPath {
        let path = NSBezierPath()
        for y in tops {
          path.move(to: NSPoint(x: 4.716, y: y))
          path.curve(to: NSPoint(x: 9.886, y: y + 0.9575), controlPoint: NSPoint(x: 6.732, y: y + 0.9575))
        }
        return path
      }
      let letters = bars(9.25, 12.171, 15.0925)
      let right = bars(9.25, 12.171)
      right.line(to: NSPoint(x: 9.886, y: 16.05))
      right.transform(using: mirror)
      letters.append(right)
      letters.lineWidth = 1.2

      ink.setStroke()
      for path in [outline, letters] {
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.stroke()
      }

      // Lighter than the mark, and as gray as the rest of it while the app is off.
      ink.withAlphaComponent(isEnabled ? 0.55 : 1).setFill()
      let rivets: [(x: CGFloat, y: CGFloat)] = [
        (2.531, 3.054), (1.292, 5.78), (0.631, 8.7), (0.491, 11.691), (0.836, 14.666), (1.694, 17.535), (3.067, 20.196),
      ]
      for (x, y) in rivets {
        for center in [x, size.width - x] {
          NSBezierPath(ovalIn: NSRect(x: center - 0.48, y: y - 0.48, width: 0.96, height: 0.96)).fill()
        }
      }
      return true
    }
    // The menu bar paints over the color of a template.
    image.isTemplate = !isRed
    image.accessibilityDescription = description(level: level, isEnabled: isEnabled, outletOff: outletOff)
    return image
  }

  static func title(level: Int?) -> String {
    level.map { "\($0)%" } ?? ""
  }

  static func description(level: Int?, isEnabled: Bool = true, outletOff: Bool = false) -> String {
    guard isEnabled else { return "EcoPub, off" }
    let charge = level.map { "EcoPub, lowest battery \($0)%" } ?? "EcoPub, battery level unavailable"
    return outletOff ? charge + ", an outlet is off" : charge
  }

  @MainActor
  static func apply(level: Int?, isEnabled: Bool = true, outletOff: Bool = false, to button: NSButton) {
    let level = isEnabled ? level : nil
    button.image = image(level: level, isEnabled: isEnabled, outletOff: outletOff)
    button.title = title(level: level)
    button.font = .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
    button.imagePosition = level == nil ? .imageOnly : .imageLeading
    let text = description(level: level, isEnabled: isEnabled, outletOff: outletOff)
    button.toolTip = text
    button.setAccessibilityLabel(text)
  }
}
