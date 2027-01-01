import AppKit

/// The menu bar mark: a barrel with the charge inside, 22 x 22 pt, drawn to the approved outline.
enum StatusIcon {
  static let size = NSSize(width: 22, height: 22)

  enum State: Equatable {
    /// The app is switched off.
    case off
    case noKey
    case noData(outletOff: Bool)
    /// The lowest charge, and whether that very battery is charging.
    case charge(Int, isCharging: Bool, outletOff: Bool)

    var outletOff: Bool {
      switch self {
      case .off, .noKey: false
      case .noData(let outletOff), .charge(_, _, let outletOff): outletOff
      }
    }
  }

  /// A closed barrel with a rim. Charging opens its sides for a bolt. An outlet that is off wins over
  /// charging: an exclamation mark takes the place of the rim, and the mark is red. Without keys it
  /// holds the EF logo, which is gray while the app is off: #919191 on white, #6c6c6c on black.
  /// The logo also stands in for a known charge the user does not want to see, without the sign of charging.
  static func image(_ state: State, showsPercentage: Bool = true) -> NSImage {
    // Coordinates match the SVG of the design: origin at the top left.
    let image = NSImage(size: size, flipped: true) { rect in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      let ink = state.outletOff ? warning : .black
      ink.setStroke()
      ink.setFill()
      context.setLineCap(.round)
      context.setLineJoin(.round)
      // One layer, so the strokes do not add up where they cross.
      context.setAlpha(state == .off ? 0.43 : 1)
      context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
      defer { context.endTransparencyLayer() }
      func stroke(_ path: CGPath, width: CGFloat = 1) {
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
      }

      if showsPercentage, case .charge(_, isCharging: true, outletOff: false) = state {
        stroke(StatusIconOutline.openBarrel)
      } else {
        stroke(StatusIconOutline.barrel)
      }
      if state.outletOff {
        stroke(StatusIconOutline.exclamationLine, width: 1.5)
        context.fillEllipse(in: CGRect(x: 10.17, y: 6.32, width: 1.66, height: 1.66))
      } else {
        stroke(StatusIconOutline.rim)
      }

      switch state {
      case .off, .noKey:
        stroke(StatusIconOutline.logo, width: 1.2)
      case .noData:
        stroke(StatusIconOutline.dash)
      case .charge(let level, let isCharging, let outletOff):
        if outletOff { context.translateBy(x: 0, y: 0.8) }
        guard showsPercentage else {
          stroke(StatusIconOutline.logo, width: 1.2)
          break
        }
        context.addPath(StatusIconOutline.reading(level, bolt: isCharging && !outletOff))
        context.fillPath()
      }
      return true
    }
    // The menu bar paints over the color of a template. The warning keeps its own, so it is drawn
    // again for a menu bar that turns light or dark.
    image.isTemplate = !state.outletOff
    image.cacheMode = .never
    image.accessibilityDescription = description(state)
    return image
  }

  private static let warning = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua, .vibrantLight, .vibrantDark]).map { [.darkAqua, .vibrantDark].contains($0) } == true
      ? NSColor(srgbRed: 1, green: 0x83 / 255, blue: 0x7b / 255, alpha: 1)
      : NSColor(srgbRed: 0xbd / 255, green: 0x28 / 255, blue: 0x20 / 255, alpha: 1)
  }

  static func description(_ state: State) -> String {
    let words = switch state {
    case .off: "EcoPub, off"
    case .noKey: "EcoPub, API key not configured"
    case .noData: "EcoPub, battery level unavailable"
    case .charge(let level, let isCharging, _): "EcoPub, lowest battery \(level)%" + (isCharging ? ", charging" : "")
    }
    return state.outletOff ? words + ", an outlet is off" : words
  }

  @MainActor
  static func apply(_ state: State, showsPercentage: Bool = true, to button: NSButton) {
    button.image = image(state, showsPercentage: showsPercentage)
    button.title = ""
    button.imagePosition = .imageOnly
    let text = description(state)
    button.toolTip = text
    button.setAccessibilityLabel(text)
  }
}
