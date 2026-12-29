import SwiftUI

/// How Ringo is coloured. `monochrome` separates parts by opacity alone, because tinted and
/// vibrant widgets discard colour and would flatten the face into a solid disc.
enum RingoStyle: Sendable {
  case fullColor
  case monochrome
}

/// Lets a complication drop the limbs and put the arc in its own accentable layer.
struct RingoLayers: OptionSet, Sendable {
  let rawValue: Int
  static let faceAndTrack = RingoLayers(rawValue: 1)
  static let arc = RingoLayers(rawValue: 2)
  static let limbs = RingoLayers(rawValue: 4)
  static let all: RingoLayers = [.faceAndTrack, .arc, .limbs]
}

/// The shared mascot (`../co-design/ringo-spec.md`). Decorative: the text beside
/// him must state the numbers.
struct RingoView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  let pose: RingoPose
  let size: CGFloat
  let ring: RingoRing
  let animated: Bool
  let style: RingoStyle
  let layers: RingoLayers
  private let track: Color?

  init(
    pose: RingoPose,
    size: CGFloat,
    ring: RingoRing = .decorative,
    animated: Bool = true,
    style: RingoStyle = .fullColor,
    layers: RingoLayers = .all,
    track: Color? = nil
  ) {
    self.pose = pose
    self.size = size
    self.ring = ring
    self.animated = animated
    self.style = style
    self.layers = layers
    self.track = track
  }

  /// Today's steps as a mood and a ring; `fraction` may exceed 1.
  init(
    fraction: Double,
    size: CGFloat,
    celebrating: Bool = false,
    animated: Bool = true,
    style: RingoStyle = .fullColor,
    layers: RingoLayers = .all,
    track: Color? = nil
  ) {
    self.init(
      pose: celebrating ? .celebrate : .mood(RingoMood(fraction: fraction)), size: size,
      ring: .progress(fraction), animated: animated, style: style, layers: layers,
      track: track)
  }

  static func layout(for size: CGFloat) -> RingoLayout {
    RingoLayout(showsHands: size >= 40, showsLegs: size >= 28)
  }

  var body: some View {
    Group {
      if moves {
        AnimatedRingo(pose: pose) { drawing($0) }
          // A new pose must start its own clock, or `celebrate` could begin mid-hop.
          .id(pose)
      } else {
        drawing(RingoMotion.keyFrame(pose: pose))
      }
    }
    .accessibilityHidden(true)
  }

  private func drawing(_ frame: RingoFrame) -> some View {
    let fraction = arcFraction
    return RingoDrawing(
      pose: pose, size: size, level: level, style: style, layers: layers, track: track,
      frame: frame, secondLap: secondLap, fraction: fraction
    )
    .animation(moves ? .linear(duration: Motion.progress) : nil, value: fraction)
  }

  private var moves: Bool { animated && !reduceMotion && !isLuminanceReduced }

  private var arcFraction: Double {
    if pose.ringMode == .full { return 1 }
    guard case .progress(let value) = ring else { return 0.7 }
    return min(max(value, 0), 1)
  }

  /// Steps past 100% are a darker second lap, never quite closing it.
  var secondLap: Double {
    guard case .progress(let value) = ring else { return 0 }
    return min(max(value - 1, 0), 0.97)
  }

  private var level: GoalLevel? {
    guard case .progress(let value) = ring else { return nil }
    return GoalLevel(fraction: value)
  }
}

private struct AnimatedRingo<Content: View>: View {
  let pose: RingoPose
  @ViewBuilder let content: (RingoFrame) -> Content

  @State private var start = Date()
  @State private var blinkSeed = Double.random(in: 0...1)

  var body: some View {
    TimelineView(.animation(minimumInterval: pose == .celebrate ? nil : 1 / 30)) { context in
      content(
        RingoMotion.frame(
          pose: pose, time: max(context.date.timeIntervalSince(start), 0), blinkSeed: blinkSeed))
    }
  }
}

private struct RingoDrawing: View, Animatable {
  /// Room for raised hands, props and confetti: `Canvas` clips to its own bounds.
  private static let margin: CGFloat = 40

  @Environment(\.colorScheme) private var scheme

  let pose: RingoPose
  let size: CGFloat
  let level: GoalLevel?
  let style: RingoStyle
  let layers: RingoLayers
  let track: Color?
  let frame: RingoFrame
  let secondLap: Double
  var fraction: Double

  var animatableData: Double {
    get { fraction }
    set { fraction = newValue }
  }

  var body: some View {
    let scale = size / RingoGeometry.canvas
    let extent = size + 2 * Self.margin * scale

    Color.clear
      .frame(width: size, height: size)
      .overlay {
        Canvas { context, _ in
          context.scaleBy(x: scale, y: scale)
          context.translateBy(x: Self.margin, y: Self.margin)
          draw(context)
        }
        .frame(width: extent, height: extent)
        .allowsHitTesting(false)
      }
  }

  private var layout: RingoLayout { RingoView.layout(for: size) }
  private var mono: Bool { style == .monochrome }
  private var limb: Color { mono ? .white : RingoPalette.limb }
  private var ink: Color { mono ? .white : RingoPalette.ink }

  /// Without colour, whatever isn't his face or progress steps back.
  /// A layer keeps overlapping parts from adding up.
  private func drawSecondary(_ context: GraphicsContext, _ draw: (GraphicsContext) -> Void) {
    guard mono else { return draw(context) }
    var dimmed = context
    dimmed.opacity = 0.5
    dimmed.drawLayer { draw($0) }
  }

  private func draw(_ context: GraphicsContext) {
    if layers.contains(.limbs), !mono {
      let width: CGFloat = pose.isSeated ? 76 : 46
      context.fill(RingoParts.ellipse(100, 189, width, 6), with: .color(.black.opacity(0.12)))
    }
    if pose.isSeated {
      drawBehindRing(context) {
        $0.fill(RingoParts.beanbag, with: .color(mono ? .white.opacity(0.3) : RingoPalette.beanbag))
        guard !mono else { return }
        $0.fill(RingoParts.beanbagShade, with: .color(RingoPalette.beanbagShade))
      }
    }
    if pose.overlays.contains(.speedLines), layers.contains(.limbs) {
      drawSpeedLines(context)
    }

    context.layer {
      // A bare face in a complication is a gauge, so its arc must start at 12 o'clock.
      guard layers.contains(.limbs) else { return }
      $0.translateBy(x: 0, y: frame.figureOffsetY + (pose.isSeated ? 14 : 0))
      $0.rotate(frame.figureRotation, about: CGPoint(x: 100, y: 188))
    } draw: { context in
      if layers.contains(.limbs), pose.overlays.contains(.cape) {
        drawBehindRing(context, seated: false) { context in
          context.layer {
            $0.rotate(frame.capeRotation, about: CGPoint(x: 78, y: 110))
          } draw: {
            $0.fill(
              RingoParts.cape, with: .color(mono ? .white.opacity(0.5) : RingoPalette.headband))
            guard !mono else { return }
            $0.fill(RingoParts.capeFold, with: .color(RingoPalette.capeShade))
          }
        }
      }
      if layers.contains(.limbs), layout.showsLegs, !pose.isSeated {
        drawSecondary(context) {
          drawLeg($0, x: 88, direction: -1, rotation: frame.leftLegRotation)
        }
        drawSecondary(context) {
          drawLeg($0, x: 112, direction: 1, rotation: frame.rightLegRotation)
        }
      }

      context.layer {
        $0.scale(frame.bodyScale, about: CGPoint(x: 100, y: 176))
      } draw: {
        drawBody($0)
      }
      if layers.contains(.limbs), layout.showsLegs, pose.isSeated {
        drawSecondary(context) { drawSole($0, x: 46, tilt: -16) }
        drawSecondary(context) { drawSole($0, x: 154, tilt: 16) }
      }
    }

    if layers.contains(.limbs) {
      for overlay in pose.overlays where overlay != .hat {
        drawOverlay(context, overlay)
      }
    }
  }

  /// Keeps scenery out of the gap between ring and face, whatever the background colour is.
  private func drawBehindRing(
    _ context: GraphicsContext, seated: Bool = true, draw: (GraphicsContext) -> Void
  ) {
    guard layers.contains(.limbs) else { return }
    let center = RingoGeometry.ringCenter
    let hole = RingoParts.circle(center.x, center.y, RingoGeometry.ringRadius)
    var clipped = context
    if seated {
      var placement = CGAffineTransform(translationX: 0, y: frame.figureOffsetY + 14)
      placement = placement.translatedBy(x: 100, y: 188)
        .rotated(by: frame.figureRotation * .pi / 180)
        .translatedBy(x: -100, y: -188)
      clipped.clip(to: hole.applying(placement), options: .inverse)
    } else {
      clipped.clip(to: hole, options: .inverse)
    }
    draw(clipped)
  }

  private func drawSpeedLines(_ context: GraphicsContext) {
    let path =
      pose == .mood(.active)
      ? RingoParts.lines((4, 120, 18, 120), (0, 138, 12, 138))
      : RingoParts.lines((-10, 84, 14, 84), (-18, 106, 8, 106), (-10, 128, 8, 128))
    context.stroke(
      path, with: .color(mono ? .white.opacity(0.5) : RingoPalette.speedLine),
      style: StrokeStyle(lineWidth: 4, lineCap: .round))
  }

  private func drawBody(_ context: GraphicsContext) {
    drawRing(context)
    if layers.contains(.faceAndTrack) {
      drawFace(context)
    }
    guard layers.contains(.limbs) else { return }
    if pose.overlays.contains(.hat) {
      drawHat(context)
    }
    if layout.showsHands {
      drawSecondary(context) { context in
        drawHand(
          context, at: pose.hands.left, mirrored: false, prop: nil,
          offset: frame.leftHandOffset, rotation: frame.leftHandRotation)
        drawHand(
          context, at: pose.hands.right, mirrored: true, prop: pose.rightHandProp,
          offset: frame.rightHandOffset, rotation: frame.rightHandRotation)
      }
    }
  }

  private func drawRing(_ context: GraphicsContext) {
    let center = RingoGeometry.ringCenter
    let circle = RingoParts.circle(center.x, center.y, RingoGeometry.ringRadius)
    let width = RingoGeometry.ringWidth

    if layers.contains(.faceAndTrack) {
      let track =
        mono ? Color.white.opacity(0.3) : self.track ?? FamilyPalette.resolve(scheme).track
      context.stroke(circle, with: .color(track), lineWidth: width)
    }
    guard layers.contains(.arc), pose.ringMode != .dim else { return }

    context.layer {
      // `Path(ellipseIn:)` starts at 3 o'clock; progress starts at 12.
      $0.rotate(frame.ringRotation - 90, about: center)
      $0.scale(CGSize(width: frame.ringScale, height: frame.ringScale), about: center)
    } draw: { context in
      if pose.ringMode == .broken {
        context.stroke(
          circle, with: .color((mono ? .white : RingoPalette.arc).opacity(0.7)),
          style: StrokeStyle(lineWidth: width, lineCap: .round, dash: [40, 26]))
      } else if fraction > 0 {
        let color = mono ? .white : level?.color(scheme: scheme) ?? RingoPalette.arc
        context.stroke(
          circle.trimmedPath(from: 0, to: fraction), with: .color(color),
          style: StrokeStyle(lineWidth: width, lineCap: .round))
        if secondLap > 0, !mono {
          context.stroke(
            circle.trimmedPath(from: 0, to: secondLap), with: .color(RingoPalette.secondLap),
            style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
      }
    }
  }

  private func drawFace(_ context: GraphicsContext) {
    let center = RingoGeometry.ringCenter
    let radius = RingoGeometry.faceRadius
    let disc = RingoParts.circle(center.x, center.y, radius)
    if mono {
      context.fill(disc, with: .color(.white.opacity(0.2)))
    } else {
      context.fill(
        disc,
        with: .linearGradient(
          Gradient(colors: [.white, RingoPalette.tint]),
          startPoint: CGPoint(x: center.x, y: center.y - radius),
          endPoint: CGPoint(x: center.x, y: center.y + radius)))
      for x in [76.0, 124] {
        context.fill(
          RingoParts.ellipse(x, 111, 7.5, 4.5), with: .color(RingoPalette.cheek.opacity(0.45)))
      }
    }

    context.layer {
      $0.translateBy(x: frame.eyeOffset.width, y: frame.eyeOffset.height)
      $0.scale(CGSize(width: 1, height: frame.eyeScaleY), about: CGPoint(x: 100, y: 98))
    } draw: {
      if pose.eyes == .sunglasses {
        $0.fill(RingoParts.sunglasses, with: .color(ink))
      } else {
        drawEye($0, x: 85, side: 1)
        drawEye($0, x: 115, side: -1)
      }
    }
    if pose.overlays.contains(.headband) {
      context.fill(
        RingoParts.headband, with: .color(mono ? .white.opacity(0.6) : RingoPalette.headband))
    }
    drawMouth(context)
  }

  private func drawEye(_ context: GraphicsContext, x: CGFloat, side: CGFloat) {
    let y: CGFloat = 98
    func strokeInk(_ path: Path) {
      context.stroke(path, with: .color(ink), style: RingoParts.inkStroke)
    }
    switch pose.eyes {
    case .sunglasses:
      break
    case .open:
      context.fill(RingoParts.circle(x, y, 5.8), with: .color(ink))
      if !mono {
        context.fill(RingoParts.circle(x + 2, y - 2.1, 1.9), with: .color(.white))
      }
    case .up:
      context.fill(RingoParts.circle(x, y - 2.5, 5.8), with: .color(ink))
      if !mono {
        context.fill(RingoParts.circle(x + 1.8, y - 5, 2), with: .color(.white))
      }
    case .closed:
      strokeInk(RingoParts.curve(x - 6.2, y - 1, x, y + 5.3, x + 6.2, y - 1))
    case .happy:
      strokeInk(RingoParts.curve(x - 6.2, y + 2.6, x, y - 5.3, x + 6.2, y + 2.6))
    case .x:
      strokeInk(
        RingoParts.lines(
          (x - 4.5, y - 4.5, x + 4.5, y + 4.5), (x + 4.5, y - 4.5, x - 4.5, y + 4.5)))
    case .squeeze:
      strokeInk(
        Path {
          $0.move(to: CGPoint(x: x - 5 * side, y: y - 4.5))
          $0.addLine(to: CGPoint(x: x + 4.5 * side, y: y))
          $0.addLine(to: CGPoint(x: x - 5 * side, y: y + 4.5))
        })
    }
  }

  private func drawMouth(_ context: GraphicsContext) {
    let scale: CGFloat = 0.9
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: 100 + x * scale, y: 116 + y * scale)
    }
    func fillOpenMouth(_ half: CGFloat, top: CGFloat, bottom: CGFloat) {
      let path = Path {
        $0.move(to: at(-half, top))
        $0.addQuadCurve(to: at(half, top), control: at(0, bottom))
        $0.closeSubpath()
      }
      context.fill(path, with: .color(ink))
      context.stroke(path, with: .color(ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
    }

    switch pose.mouth {
    case .smile:
      let path = Path {
        $0.move(to: at(-7, -1))
        $0.addQuadCurve(to: at(7, -1), control: at(0, 6))
      }
      context.stroke(path, with: .color(ink), style: RingoParts.inkStroke)
    case .big:
      fillOpenMouth(11, top: -4, bottom: 15)
      if !mono {
        context.fill(RingoParts.ellipse(100, 121, 4, 2.3), with: .color(RingoPalette.cheek))
      }
    case .chew:
      fillOpenMouth(8, top: -2, bottom: 8)
    case .o:
      context.fill(RingoParts.ellipse(100, 117, 3.6, 4.5), with: .color(ink))
    case .wobbly:
      let path = Path {
        $0.move(to: at(-9, 1))
        $0.addQuadCurve(to: at(0, 1), control: at(-4.5, -4))
        $0.addQuadCurve(to: at(9, 1), control: at(4.5, 6))
      }
      context.stroke(path, with: .color(ink), style: RingoParts.inkStroke)
    case .flat:
      let path = Path {
        $0.move(to: at(-6, 0))
        $0.addLine(to: at(6, 0))
      }
      context.stroke(path, with: .color(ink), style: RingoParts.inkStroke)
    }
  }

  private func drawLeg(
    _ context: GraphicsContext, x: CGFloat, direction: CGFloat, rotation: Double
  ) {
    let foot = x + 4 * direction
    context.layer {
      $0.rotate(rotation, about: CGPoint(x: x, y: 160))
    } draw: { context in
      context.stroke(
        RingoParts.lines((x, 160, x + 2 * direction, 182)), with: .color(limb),
        style: StrokeStyle(lineWidth: 9, lineCap: .round))
      let sneaker = RingoParts.ellipse(foot, 184, 11, 6)
      context.fill(sneaker, with: .color(.white))
      guard !mono else { return }
      context.stroke(sneaker, with: .color(RingoPalette.sneakerOutline), lineWidth: 1.5)
      context.stroke(
        RingoParts.lines((foot - 6, 182, foot + 6, 182)), with: .color(limb),
        style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
  }

  /// Seated, he faces the viewer, so only the bottoms of his sneakers show.
  private func drawSole(_ context: GraphicsContext, x: CGFloat, tilt: Double) {
    context.layer {
      $0.translateBy(x: x, y: 158)
      $0.rotate(by: .degrees(tilt))
    } draw: { context in
      let sole = RingoParts.ellipse(0, 0, 12.5, 15.5)
      context.fill(sole, with: .color(.white))
      guard !mono else { return }
      context.stroke(sole, with: .color(RingoPalette.sneakerOutline), lineWidth: 1.5)
      context.fill(RingoParts.ellipse(0, 2, 7, 9), with: .color(limb))
    }
  }

  private func drawHand(
    _ context: GraphicsContext, at origin: CGPoint, mirrored: Bool, prop: RingoProp?,
    offset: CGSize, rotation: Double
  ) {
    context.layer {
      $0.translateBy(x: origin.x, y: origin.y)
      $0.scaleBy(x: mirrored ? -1 : 1, y: 1)
      $0.translateBy(x: offset.width, y: offset.height)
      $0.rotate(rotation, about: prop?.pivot ?? CGPoint(x: -1, y: 0))
    } draw: { context in
      if prop == .palm {
        context.fill(RingoParts.circle(0, 0, 10.5), with: .color(limb))
        for (index, x) in [-7, -2.3, 2.3, 7].enumerated() {
          let y = -19 + abs(CGFloat(index) - 1.5) * 2
          context.fill(
            RingoParts.rect(x - 2.2, y, 4.4, 12, radius: 2.2), with: .color(limb))
        }
        context.fill(RingoParts.circle(-12, 2, 4), with: .color(limb))
        return
      }
      if let prop {
        drawProp(context, prop)
      }
      context.fill(RingoParts.circle(0, 0, 9.5), with: .color(limb))
      context.fill(RingoParts.circle(-7, -4, 4.6), with: .color(limb))
      if !mono {
        context.fill(RingoParts.circle(-2.5, -3.5, 2.6), with: .color(.white.opacity(0.35)))
      }
    }
  }

  private func drawProp(_ context: GraphicsContext, _ prop: RingoProp) {
    if prop == .plate {
      let plate = RingoParts.circle(-18, -14, 17)
      context.fill(plate, with: .color(.white))
      context.stroke(plate, with: .color(RingoPalette.plateRim), lineWidth: 3)
      context.stroke(
        RingoParts.circle(-18, -14, 11), with: .color(RingoPalette.plateWell), lineWidth: 2)
      return
    }

    var context = context
    context.scaleBy(x: -1, y: 1)
    func stroke(_ path: Path, _ color: Color, _ width: CGFloat) {
      context.stroke(
        path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    switch prop {
    case .fork:
      stroke(RingoParts.lines((0, -2, -6, -32)), RingoPalette.cutlery, 3)
      stroke(
        RingoParts.lines((-12, -34, -11, -45), (-6, -34, -6, -46), (0, -34, -1, -45)),
        RingoPalette.cutlery, 2.4)
      stroke(RingoParts.curve(-12, -35, -6, -28, 0, -35), RingoPalette.cutlery, 2.4)
    case .plug:
      stroke(RingoParts.cable, RingoPalette.cable(scheme), 3.2)
      context.fill(
        RingoParts.rect(-9, -9, 17, 17, radius: 4), with: .color(RingoPalette.plug(scheme)))
      for y in [-6, 1.5] {
        context.fill(
          RingoParts.rect(8, y, 8, 3.2, radius: 1.2), with: .color(RingoPalette.prong))
      }
      stroke(
        RingoParts.lines((22, -12, 27, -17), (24, -1, 31, -1), (22, 10, 27, 15)),
        RingoPalette.spark.opacity(frame.sparkOpacity), 2.6)
    case .wrench:
      stroke(RingoParts.lines((2, -2, 18, -22)), RingoPalette.steel, 6)
      context.fill(RingoParts.circle(21, -27, 8.5), with: .color(RingoPalette.steel))
      context.layer {
        $0.rotate(40, about: CGPoint(x: 21, y: -33))
      } draw: {
        $0.fill(
          RingoParts.rect(18, -38, 7, 8), with: .color(FamilyPalette.resolve(scheme).card))
      }
    case .plate, .palm:
      break
    }
  }

  private func drawHat(_ context: GraphicsContext) {
    let dome = Path {
      $0.move(to: CGPoint(x: 64, y: 48))
      $0.addQuadCurve(to: CGPoint(x: 136, y: 48), control: CGPoint(x: 100, y: 4))
      $0.closeSubpath()
    }
    context.fill(dome, with: .color(RingoPalette.yellow))
    context.fill(
      RingoParts.rect(96.5, 16, 7, 31, radius: 3.5), with: .color(RingoPalette.hatShade))
    context.fill(
      RingoParts.rect(56, 44, 88, 9, radius: 4.5), with: .color(RingoPalette.hatShade))
  }

  private func drawOverlay(_ context: GraphicsContext, _ overlay: RingoOverlay) {
    switch overlay {
    case .question:
      context.layer {
        $0.translateBy(x: 0, y: frame.questionOffsetY)
        $0.rotate(frame.questionRotation, about: CGPoint(x: 168, y: 38))
      } draw: {
        drawGlyph($0, "?", size: 34, color: RingoPalette.question, x: 158, baseline: 50)
      }

    case .sweat:
      context.layer {
        $0.opacity = frame.sweat.opacity
        $0.translateBy(x: 0, y: 26 * frame.sweat.progress)
      } draw: {
        $0.fill(RingoParts.sweatDrop, with: .color(RingoPalette.water))
      }

    case .cloud:
      context.layer {
        $0.translateBy(x: frame.cloudOffsetX, y: 0)
      } draw: { context in
        context.fill(RingoParts.cloud, with: .color(RingoPalette.cloud))
        for (x, drop) in zip([84.0, 100, 116], frame.drops) {
          context.layer {
            $0.opacity = drop.opacity
            $0.translateBy(x: 0, y: 22 * drop.progress)
          } draw: {
            $0.stroke(
              RingoParts.lines((x, 42, x - 2, 48)), with: .color(RingoPalette.water),
              style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
          }
        }
      }

    case .zzz:
      let drift =
        pose == .mood(.lazy) ? CGSize(width: 26, height: -46) : CGSize(width: 14, height: -30)
      for (glyph, z) in zip([("z", 16.0), ("z", 20), ("Z", 25)], frame.zs) {
        let scale = 0.6 + 0.55 * z.progress
        context.layer {
          $0.opacity = z.opacity
          $0.translateBy(x: drift.width * z.progress, y: drift.height * z.progress)
          $0.scale(CGSize(width: scale, height: scale), about: CGPoint(x: 148, y: 52))
        } draw: {
          drawGlyph(
            $0, glyph.0, size: glyph.1, color: RingoPalette.zzz(scheme), x: 148, baseline: 52)
        }
      }

    case .lock:
      context.layer {
        $0.rotate(frame.lockRotation, about: CGPoint(x: 170.5, y: 141.5))
      } draw: {
        $0.stroke(RingoParts.shackle, with: .color(RingoPalette.steel), lineWidth: 4.5)
        $0.fill(
          RingoParts.rect(155, 158, 31, 26, radius: 6), with: .color(RingoPalette.yellow))
        $0.fill(RingoParts.circle(170.5, 168.5, 3.4), with: .color(RingoPalette.keyhole))
        $0.fill(
          RingoParts.rect(169.3, 170, 2.4, 7, radius: 1), with: .color(RingoPalette.keyhole))
      }

    case .rolledMat:
      context.fill(
        RingoParts.rect(146, 166, 50, 20, radius: 10), with: .color(RingoPalette.mat))
      context.fill(RingoParts.circle(186, 176, 10), with: .color(RingoPalette.matEnd))
      context.stroke(RingoParts.matSpiral, with: .color(RingoPalette.mat), lineWidth: 2)

    case .sparkles:
      let stars: [(CGFloat, CGFloat, CGFloat, Color)] = [
        (30, 96, 7, RingoPalette.yellow), (172, 98, 6, RingoPalette.cheek),
        (100, 24, 6, RingoPalette.water),
      ]
      for (star, amount) in zip(stars, frame.sparkles) where amount > 0 {
        context.fill(
          RingoParts.star(star.0, star.1, star.2 * amount), with: .color(star.3.opacity(amount)))
      }

    case .confetti:
      let colors = RingoPalette.confetti(scheme)
      for (index, piece) in frame.confetti.enumerated() where piece.opacity > 0 {
        let fall = 1 - pow(1 - piece.progress, 2)
        let drift = CGFloat((index * 29) % 50 - 25)
        let turn = Double(200 + (index * 97) % 500)
        context.layer {
          $0.opacity = piece.opacity
          $0.translateBy(
            x: CGFloat(14 + (index * 41) % 172) + 3 + drift * fall, y: 1.5 - 10 + 210 * fall)
          $0.rotate(by: .degrees(turn * fall))
        } draw: {
          $0.fill(
            RingoParts.rect(-3, -5.5, 6, 11, radius: 1.5),
            with: .color(colors[index % colors.count]))
        }
      }

    case .hat, .headband, .beanbag, .cape, .speedLines:
      break
    }
  }

  private func drawGlyph(
    _ context: GraphicsContext, _ glyph: String, size: CGFloat, color: Color, x: CGFloat,
    baseline: CGFloat
  ) {
    // SF's line box is centred about 0.355 em above the baseline.
    context.draw(
      Text(glyph).font(.system(size: size, weight: .heavy, design: .rounded))
        .foregroundColor(color),
      at: CGPoint(x: x, y: baseline - 0.355 * size), anchor: .leading)
  }
}

extension RingoProp {
  /// Centre of the hand plus prop in hand space, which the reference rotates about.
  fileprivate var pivot: CGPoint {
    switch self {
    case .plug: CGPoint(x: 6.5, y: 21.5)
    case .wrench: CGPoint(x: -10, y: -15)
    case .fork, .plate, .palm: CGPoint(x: -1, y: 0)
    }
  }
}

private struct RingoPoseGrid: View {
  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: Spacing.xxl) {
      ForEach(RingoPose.shared, id: \.self) { pose in
        VStack(spacing: Spacing.s) {
          RingoView(pose: pose, size: 110)
          Text(verbatim: "\(pose)").font(.caption2)
        }
      }
    }
    .padding(Spacing.xxl)
  }
}

#Preview("Ringo poses") {
  ScrollView { RingoPoseGrid() }.familyBackground()
}

#Preview("Ringo dark") {
  ScrollView { RingoPoseGrid() }.familyBackground().preferredColorScheme(.dark)
}

#Preview("Ringo moods") {
  VStack(spacing: Spacing.s) {
    ForEach([0.15, 0.42, 0.76, 1.12, 1.72], id: \.self) {
      RingoView(fraction: $0, size: 120)
    }
  }
  .familyBackground()
}

#Preview("Ringo progress") {
  VStack(spacing: Spacing.s) {
    ForEach([0.31, 0.62, 0.94, 1.05], id: \.self) {
      RingoView(pose: .idle, size: 120, ring: .progress($0))
    }
    RingoView(pose: .celebrate, size: 120, ring: .progress(1))
  }
  .familyBackground()
}

#Preview("Ringo sizes") {
  VStack(spacing: Spacing.s) {
    ForEach([16, 20, 24, 28, 32, 40, 64, 96, 150], id: \.self) {
      RingoView(pose: .idle, size: $0)
    }
  }
  .familyBackground()
}
