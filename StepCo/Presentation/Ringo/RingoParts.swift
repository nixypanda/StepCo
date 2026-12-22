import SwiftUI

/// Ringo's shapes in the 200 × 200 canvas, ported from
/// `../co-design/reference/ringo-reference.html`.
enum RingoParts {
  static let inkStroke = StrokeStyle(lineWidth: 3.15, lineCap: .round, lineJoin: .round)

  static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
    ellipse(x, y, r, r)
  }

  static func ellipse(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
    Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: 2 * rx, height: 2 * ry))
  }

  static func rect(
    _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, radius: CGFloat = 0
  ) -> Path {
    Path(
      roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius,
      style: .circular)
  }

  static func lines(_ segments: (CGFloat, CGFloat, CGFloat, CGFloat)...) -> Path {
    Path { path in
      for (x1, y1, x2, y2) in segments {
        path.move(to: CGPoint(x: x1, y: y1))
        path.addLine(to: CGPoint(x: x2, y: y2))
      }
    }
  }

  static func curve(
    _ x1: CGFloat, _ y1: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ x2: CGFloat, _ y2: CGFloat
  ) -> Path {
    Path { path in
      path.move(to: CGPoint(x: x1, y: y1))
      path.addQuadCurve(to: CGPoint(x: x2, y: y2), control: CGPoint(x: cx, y: cy))
    }
  }

  static func star(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) -> Path {
    Path { path in
      let center = CGPoint(x: x, y: y)
      path.move(to: CGPoint(x: x, y: y - size))
      for (dx, dy) in [(size, 0), (0, size), (-size, 0), (0, -size)] {
        path.addQuadCurve(to: CGPoint(x: x + dx, y: y + dy), control: center)
      }
      path.closeSubpath()
    }
  }

  static let cloud = Path { path in
    path.move(to: CGPoint(x: 70, y: 22))
    path.addSVGArc(to: CGPoint(x: 92, y: 13), radius: 12)
    path.addSVGArc(to: CGPoint(x: 120, y: 17), radius: 15)
    path.addSVGArc(to: CGPoint(x: 123, y: 38), radius: 11)
    path.addLine(to: CGPoint(x: 71, y: 38))
    path.addSVGArc(to: CGPoint(x: 70, y: 22), radius: 9)
    path.closeSubpath()
  }

  static let sweatDrop = Path { path in
    path.move(to: CGPoint(x: 158, y: 62))
    path.addQuadCurve(to: CGPoint(x: 158, y: 76), control: CGPoint(x: 165, y: 72))
    path.addQuadCurve(to: CGPoint(x: 158, y: 62), control: CGPoint(x: 151, y: 72))
    path.closeSubpath()
  }

  static let shackle = Path { path in
    path.move(to: CGPoint(x: 161, y: 160))
    path.addLine(to: CGPoint(x: 161, y: 151))
    path.addSVGArc(to: CGPoint(x: 180, y: 151), radius: 9.5)
    path.addLine(to: CGPoint(x: 180, y: 160))
  }

  static let cable = Path { path in
    path.move(to: CGPoint(x: -2, y: 8))
    path.addCurve(
      to: CGPoint(x: -44, y: 60), control1: CGPoint(x: 4, y: 36), control2: CGPoint(x: -18, y: 52))
  }

  static let beanbag = Path { path in
    path.move(to: CGPoint(x: 8, y: 184))
    path.addQuadCurve(to: CGPoint(x: 22, y: 96), control: CGPoint(x: -4, y: 120))
    path.addQuadCurve(to: CGPoint(x: 66, y: 104), control: CGPoint(x: 44, y: 78))
    path.addQuadCurve(to: CGPoint(x: 168, y: 160), control: CGPoint(x: 120, y: 140))
    path.addQuadCurve(to: CGPoint(x: 178, y: 186), control: CGPoint(x: 188, y: 172))
    path.addQuadCurve(to: CGPoint(x: 164, y: 191), control: CGPoint(x: 174, y: 191))
    path.addLine(to: CGPoint(x: 18, y: 191))
    path.addQuadCurve(to: CGPoint(x: 8, y: 184), control: CGPoint(x: 9, y: 191))
    path.closeSubpath()
  }

  static let beanbagShade = Path { path in
    path.move(to: CGPoint(x: 8, y: 184))
    path.addQuadCurve(to: CGPoint(x: 14, y: 126), control: CGPoint(x: 4, y: 150))
    path.addQuadCurve(to: CGPoint(x: 96, y: 178), control: CGPoint(x: 30, y: 172))
    path.addQuadCurve(to: CGPoint(x: 180, y: 172), control: CGPoint(x: 150, y: 182))
    path.addQuadCurve(to: CGPoint(x: 164, y: 191), control: CGPoint(x: 184, y: 191))
    path.addLine(to: CGPoint(x: 18, y: 191))
    path.addQuadCurve(to: CGPoint(x: 8, y: 184), control: CGPoint(x: 9, y: 191))
    path.closeSubpath()
  }

  static let cape = Path { path in
    path.move(to: CGPoint(x: 72, y: 74))
    path.addQuadCurve(to: CGPoint(x: 2, y: 70), control: CGPoint(x: 34, y: 84))
    path.addQuadCurve(to: CGPoint(x: -8, y: 142), control: CGPoint(x: -14, y: 100))
    path.addQuadCurve(to: CGPoint(x: 32, y: 150), control: CGPoint(x: 18, y: 134))
    path.addQuadCurve(to: CGPoint(x: 84, y: 160), control: CGPoint(x: 56, y: 134))
    path.closeSubpath()
  }

  static let capeFold = Path { path in
    path.move(to: CGPoint(x: 72, y: 100))
    path.addQuadCurve(to: CGPoint(x: -8, y: 142), control: CGPoint(x: 30, y: 112))
    path.addQuadCurve(to: CGPoint(x: 32, y: 150), control: CGPoint(x: 18, y: 134))
    path.addQuadCurve(to: CGPoint(x: 84, y: 160), control: CGPoint(x: 56, y: 134))
    path.closeSubpath()
  }

  static let headband = Path { path in
    path.move(to: CGPoint(x: 61, y: 80))
    path.addQuadCurve(to: CGPoint(x: 139, y: 80), control: CGPoint(x: 100, y: 62))
    path.addLine(to: CGPoint(x: 141.5, y: 89))
    path.addQuadCurve(to: CGPoint(x: 58.5, y: 89), control: CGPoint(x: 100, y: 71))
    path.closeSubpath()
  }

  static let sunglasses = Path { path in
    path.move(to: CGPoint(x: 70, y: 90))
    path.addLine(to: CGPoint(x: 130, y: 90))
    path.addLine(to: CGPoint(x: 130, y: 95))
    path.addQuadCurve(to: CGPoint(x: 116, y: 108), control: CGPoint(x: 128, y: 108))
    path.addQuadCurve(to: CGPoint(x: 103, y: 97), control: CGPoint(x: 105, y: 108))
    path.addLine(to: CGPoint(x: 97, y: 97))
    path.addQuadCurve(to: CGPoint(x: 84, y: 108), control: CGPoint(x: 95, y: 108))
    path.addQuadCurve(to: CGPoint(x: 70, y: 95), control: CGPoint(x: 72, y: 108))
    path.closeSubpath()
  }

  static let matSpiral = Path { path in
    path.move(to: CGPoint(x: 181, y: 176))
    path.addSVGArc(to: CGPoint(x: 186, y: 181), radius: 5, largeArc: true)
  }
}

extension Path {
  /// SVG `a r r 0 largeArc 1`: a circular arc running clockwise on screen.
  fileprivate mutating func addSVGArc(to end: CGPoint, radius: CGFloat, largeArc: Bool = false) {
    guard let start = currentPoint else { return }
    let half = CGPoint(x: (start.x - end.x) / 2, y: (start.y - end.y) / 2)
    let halfLength = hypot(half.x, half.y)
    let r = max(radius, halfLength)
    let factor = (r * r - halfLength * halfLength).squareRoot() / halfLength * (largeArc ? -1 : 1)
    let center = CGPoint(
      x: (start.x + end.x) / 2 + factor * half.y, y: (start.y + end.y) / 2 - factor * half.x)
    addArc(
      center: center, radius: r,
      startAngle: .radians(atan2(start.y - center.y, start.x - center.x)),
      endAngle: .radians(atan2(end.y - center.y, end.x - center.x)),
      clockwise: false)
  }
}

extension GraphicsContext {
  func layer(_ transform: (inout GraphicsContext) -> Void, draw: (GraphicsContext) -> Void) {
    var copy = self
    transform(&copy)
    draw(copy)
  }

  mutating func rotate(_ degrees: Double, about point: CGPoint) {
    translateBy(x: point.x, y: point.y)
    rotate(by: .degrees(degrees))
    translateBy(x: -point.x, y: -point.y)
  }

  mutating func scale(_ size: CGSize, about point: CGPoint) {
    translateBy(x: point.x, y: point.y)
    scaleBy(x: size.width, y: size.height)
    translateBy(x: -point.x, y: -point.y)
  }
}
