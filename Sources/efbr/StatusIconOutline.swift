import AppKit

/// The outlines of the menu bar mark, as SVG path data of the approved design in a box of 22 x 22.
enum StatusIconOutline {
  static let barrel = path("M3 3.5C5 -.4 17 -.4 19 3.5C21.7 8 21 16 18.5 19Q11 23 3.5 19C1 16 .3 8 3 3.5Z")
  static let openBarrel = path("""
    M1.56831 7.50000C1.84075 6.03242 2.30904 4.65160 3.00000 3.50000C5 -.4 17 -.4 19 3.5\
    C19.69096 4.65160 20.15925 6.03242 20.43169 7.50000\
    M19.64308 17.00000C19.32350 17.79044 18.93957 18.47251 18.50000 19.00000Q11 23 3.5 19\
    C3.06043 18.47251 2.67650 17.79044 2.35692 17.00000
    """)
  static let rim = path("M3 3.5C5 6.7 17 6.7 19 3.5")
  static let exclamationLine = path("M11 2.8V5.1")
  static let dash = path("M8 12.6H14")
  static let logo = path("""
    M-6.284 -3.4Q-4.268 -2.4425 -1.114 -2.4425M-6.284 -.479Q-4.268 .4785 -1.114 .4785\
    M-6.284 2.4425Q-4.268 3.4 -1.114 3.4M6.284 -3.4Q4.268 -2.4425 1.114 -2.4425\
    M6.284 -.479Q4.268 .4785 1.114 .4785V3.4
    """, CGAffineTransform(translationX: 11, y: 12.6))

  /// The number with its percent sign in the middle, after the bolt when there is one.
  static func reading(_ level: Int, bolt hasBolt: Bool) -> CGPath {
    let number = CGMutablePath()
    let digits = Array(String(level))
    for (index, digit) in digits.enumerated() {
      let middle = lastDigit - digitWidth * CGFloat(digits.count - 1 - index)
      number.addPath(glyph(digit, isLast: index == digits.count - 1), transform: CGAffineTransform(translationX: middle, y: 0))
    }
    number.addPath(percent)

    let box = number.boundingBoxOfPath, gap = 0.8
    let boltWidth = hasBolt ? bolt.boundingBoxOfPath.width + gap : 0
    let left = (StatusIcon.size.width - boltWidth - box.width * scale) / 2
    let reading = CGMutablePath()
    if hasBolt { reading.addPath(bolt, transform: CGAffineTransform(translationX: left, y: 0)) }
    reading.addPath(number, transform: CGAffineTransform(
      a: scale, b: 0, c: 0, d: -scale, tx: left + boltWidth - box.minX * scale, ty: baseline + bottom * scale))
    return reading
  }

  // The design has the outlines of 0, 1, the percent sign and the bolt. They share one bottom line
  // and point up; a digit takes the width of a zero.
  private static let scale = 0.0047445223644269, baseline = 14.608856400704092
  private static let bottom: CGFloat = 1730, height: CGFloat = 994.35, digitWidth: CGFloat = 840.5, lastDigit: CGFloat = 2817

  /// A digit around x = 0. The system font draws the ones the design has no outline for: its semibold
  /// digits have the form and the weight of the approved ones.
  private static func glyph(_ digit: Character, isLast: Bool) -> CGPath {
    // The two zeros of the approved 100% differ slightly.
    if digit == "0" { return isLast ? lastZero : middleZero }
    if digit == "1" { return one }
    let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
    func outline(_ digit: Character) -> (path: CGPath, advance: CGFloat)? {
      var character = Array(String(digit).utf16), glyph = [CGGlyph(0)], advance = CGSize.zero
      guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
            let path = CTFontCreatePathForGlyph(font, glyph[0], nil) else { return nil }
      CTFontGetAdvancesForGlyphs(font, .horizontal, glyph, &advance, 1)
      return (path, advance.width)
    }
    guard let drawn = outline(digit), let box = outline("0")?.path.boundingBoxOfPath else { return CGMutablePath() }
    let size = height / box.height
    var place = CGAffineTransform(a: size, b: 0, c: 0, d: size, tx: -drawn.advance / 2 * size, ty: bottom - box.minY * size)
    return drawn.path.copy(using: &place) ?? drawn.path
  }

  private static let middleZero = path("""
    M1891 2714 c-80 -18 -98 -29 -159 -103 -44 -53 -52 -70 -78 -172 -41 -161 -40 -289 3 -446 33 -118 56 -158 \
    126 -214 50 -40 84 -49 192 -49 118 0 151 10 205 64 83 82 109 125 110 187 0 14 9 59 20 100 23 88 26 197 5 \
    264 -8 27 -20 82 -26 123 -8 48 -20 83 -34 101 -12 14 -26 33 -31 42 -20 37 -95 88 -144 98 -89 19 -124 20 \
    -189 5z m154 -174 c22 -17 53 -59 73 -98 l35 -67 1 -150 c1 -136 -1 -153 -20 -186 -12 -20 -27 -52 -33 -72 \
    -14 -40 -81 -87 -125 -87 -36 0 -105 45 -116 76 -5 13 -20 38 -32 55 -22 29 -23 39 -23 212 l0 182 37 59 \
    c68 108 133 132 203 76z
    """, CGAffineTransform(translationX: digitWidth - lastDigit, y: 0))
  private static let lastZero = path("""
    M2731 2714 c-80 -18 -98 -29 -159 -103 -44 -53 -52 -70 -78 -172 -40 -158 -39 -287 3 -445 32 -119 55 -158 \
    126 -215 50 -40 84 -49 192 -49 117 0 150 10 205 62 78 75 109 127 110 189 0 14 9 59 20 100 23 88 26 197 5 \
    264 -8 27 -20 82 -26 123 -8 48 -20 83 -34 101 -12 14 -26 33 -31 42 -20 37 -95 88 -144 98 -89 19 -124 20 \
    -189 5z m154 -174 c22 -17 53 -59 73 -97 l35 -68 1 -150 c1 -136 -1 -153 -20 -186 -12 -20 -27 -52 -33 -72 \
    -14 -40 -81 -87 -125 -87 -36 0 -105 45 -116 76 -5 13 -20 38 -32 55 -22 29 -23 39 -23 212 l0 182 37 59 \
    c68 108 133 132 203 76z
    """, CGAffineTransform(translationX: -lastDigit, y: 0))
  private static let one = path("""
    M1224 2678 c-47 -37 -86 -66 -135 -98 -25 -16 -51 -41 -57 -55 -17 -38 -15 -120 3 -139 14 -14 20 -13 60 6 \
    25 12 45 26 45 30 0 11 76 58 94 58 8 0 17 -7 20 -16 3 -9 6 -168 6 -354 0 -390 -5 -370 90 -370 96 0 90 \
    -34 90 476 0 288 -4 452 -10 465 -9 16 -22 19 -94 19 -71 0 -87 -3 -112 -22z
    """, CGAffineTransform(translationX: digitWidth * 2 - lastDigit, y: 0))
  private static let percent = path("""
    M3422 2697 c-35 -10 -48 -21 -77 -66 -40 -63 -49 -111 -43 -227 4 -68 9 -90 26 -112 12 -15 27 -36 33 -48 \
    13 -26 102 -64 149 -64 64 0 131 37 170 93 l35 51 0 126 c0 105 -3 130 -18 151 -10 13 -27 38 -38 56 -16 25 \
    -31 34 -70 42 -62 14 -112 13 -167 -2z m127 -143 c49 -62 51 -155 6 -200 -30 -30 -59 -30 -90 0 -32 32 -42 \
    101 -20 151 32 78 68 95 104 49z M4114 2701 c-22 -6 -74 -64 -109 -122 -50 -81 -63 -100 -83 -122 -12 -13 \
    -22 -28 -22 -34 0 -5 -9 -18 -19 -27 -11 -10 -29 -37 -39 -59 -11 -23 -29 -51 -41 -61 -12 -11 -21 -23 -21 \
    -29 0 -5 -12 -24 -27 -42 -16 -17 -36 -45 -45 -61 -10 -16 -31 -49 -48 -74 -17 -25 -38 -58 -48 -74 -9 -16 \
    -29 -43 -43 -60 -15 -17 -29 -41 -33 -54 -4 -12 -16 -26 -26 -32 -10 -5 -24 -26 -30 -45 -16 -49 -1 -65 61 \
    -65 40 0 55 5 84 31 19 17 35 37 35 43 0 7 9 21 21 32 12 10 30 35 40 54 11 19 31 51 44 70 13 19 34 49 45 \
    65 11 17 32 46 45 65 13 19 33 51 44 70 10 19 28 44 40 54 12 11 21 24 21 31 0 7 9 20 19 29 11 10 29 38 40 \
    62 12 24 25 44 31 44 5 0 17 15 26 33 9 17 26 44 38 58 12 15 29 39 38 55 10 16 31 49 47 74 36 55 38 78 9 \
    84 -58 12 -74 13 -94 7z M4092 2239 c-57 -34 -78 -66 -106 -161 -21 -75 -20 -93 10 -187 20 -64 34 -88 65 \
    -116 39 -35 40 -35 132 -35 50 0 97 4 102 8 6 4 26 25 46 48 32 36 38 52 48 123 9 63 9 99 0 162 -11 75 -15 \
    85 -50 119 -81 78 -158 90 -247 39z m151 -150 c31 -38 20 -188 -16 -211 -16 -10 -75 -10 -81 0 -3 5 -9 35 \
    -14 66 -10 61 0 139 20 163 16 20 68 9 91 -18z
    """)
  /// From x = 0, already in points.
  private static let bolt = path("""
    M6527 2922 c-15 -10 -37 -32 -50 -49 -12 -16 -29 -37 -37 -46 -8 -9 -28 -32 -45 -53 -16 -20 -44 -53 -61 \
    -72 -31 -34 -50 -58 -117 -137 -19 -22 -38 -47 -43 -56 -5 -9 -31 -43 -59 -74 -210 -242 -227 -265 -223 \
    -302 3 -24 9 -29 43 -35 22 -4 103 -7 180 -7 77 1 148 0 158 0 25 -1 22 -55 -8 -116 -14 -27 -25 -57 -25 \
    -65 0 -8 -14 -42 -30 -75 -16 -33 -30 -69 -30 -80 0 -11 -14 -47 -30 -80 -58 -116 -33 -203 45 -155 19 12 \
    35 25 35 28 0 4 15 24 33 44 17 21 46 54 62 74 17 21 44 52 60 71 67 76 92 105 123 145 41 54 158 196 183 \
    223 95 104 141 170 137 202 -3 24 -9 29 -43 35 -22 4 -105 7 -185 7 -80 -1 -151 -1 -157 0 -19 2 -16 61 6 \
    102 11 20 25 56 31 80 7 24 23 64 36 89 13 25 24 54 24 65 0 11 14 47 30 80 37 73 41 148 11 165 -25 13 -21 \
    13 -54 -8z
    """, CGAffineTransform(
    a: 0.0032935799904719345, b: 0, c: 0, d: -0.0032935799904719345,
    tx: -5891.52685546875 * 0.0032935799904719345, ty: baseline + 1506.5316162109375 * 0.0032935799904719345))

  /// Reads the commands these outlines use: M, L, H, V, C, Q and Z, relative in lower case.
  private static func path(_ data: String, _ transform: CGAffineTransform = .identity) -> CGPath {
    let tokens = data.matches(of: #/[A-Za-z]|-?[0-9]*\.?[0-9]+/#).map { String($0.output) }
    let path = CGMutablePath()
    var index = 0, command = ""
    func number() -> CGFloat {
      defer { index += 1 }
      return CGFloat(Double(tokens[index])!)
    }
    while index < tokens.count {
      if Double(tokens[index]) == nil {
        command = tokens[index]
        index += 1
      }
      let current = path.isEmpty ? .zero : path.currentPoint
      let origin = command == command.lowercased() ? current : .zero
      func point() -> CGPoint {
        let x = number(), y = number()
        return CGPoint(x: origin.x + x, y: origin.y + y)
      }
      switch command.uppercased() {
      case "M": path.move(to: point())
      case "L": path.addLine(to: point())
      case "H": path.addLine(to: CGPoint(x: origin.x + number(), y: current.y))
      case "V": path.addLine(to: CGPoint(x: current.x, y: origin.y + number()))
      case "C":
        let first = point(), second = point()
        path.addCurve(to: point(), control1: first, control2: second)
      case "Q":
        let control = point()
        path.addQuadCurve(to: point(), control: control)
      case "Z": path.closeSubpath()
      default: preconditionFailure("Unknown command \(command)")
      }
    }
    var transform = transform
    return path.copy(using: &transform) ?? path
  }
}
