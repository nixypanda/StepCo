import CoreGraphics
import Foundation

/// Every animated value of one Ringo drawing, in canvas units and degrees.
struct RingoFrame: Equatable, Sendable {
  var bodyScale = CGSize(width: 1, height: 1)
  var figureOffsetY = 0.0
  var figureRotation = 0.0
  var ringRotation = 0.0
  var ringScale = 1.0
  var eyeScaleY = 1.0
  var eyeOffset = CGSize.zero
  var leftHandOffset = CGSize.zero
  /// Right-hand values apply inside its mirrored space, like the reference.
  var rightHandOffset = CGSize.zero
  var leftHandRotation = 0.0
  var rightHandRotation = 0.0
  var leftLegRotation = 0.0
  var rightLegRotation = 0.0

  var capeRotation = 0.0
  var questionOffsetY = 0.0
  var questionRotation = 0.0
  var cloudOffsetX = 0.0
  var lockRotation = 0.0
  var sparkOpacity = 1.0
  var sweat = RingoParticle(progress: 0, opacity: 1)
  var drops = Array(repeating: RingoParticle(progress: 0, opacity: 1), count: 3)
  var zs = [0.15, 0.45, 0.75].map { RingoParticle(progress: $0, opacity: 1) }
  var sparkles = [1.0, 1, 1]
  /// Empty when hidden (key frames).
  var confetti: [RingoParticle] = []
}

struct RingoParticle: Equatable, Sendable {
  var progress: Double
  var opacity: Double
}

enum RingoMotion {
  static let celebrationDuration = 1.6
  /// Ringo lands and the confetti fades before the mood pose takes over.
  static let celebrationSettle = 0.4
  static let confettiCount = 16

  /// Static pose for Reduce Motion, widgets and complications.
  static func keyFrame(pose: RingoPose) -> RingoFrame {
    var frame = RingoFrame()
    switch pose {
    case .celebrate:
      frame.leftHandRotation = -12
      frame.rightHandRotation = -12
    case .mood(let mood):
      let stance = mood.stance
      frame.figureRotation = stance.lean
      frame.figureOffsetY = stance.offsetY
      frame.leftLegRotation = stance.leftLeg
      frame.rightLegRotation = stance.rightLeg
    default:
      break
    }
    return frame
  }

  static func frame(pose: RingoPose, time: Double, blinkSeed: Double) -> RingoFrame {
    var frame = keyFrame(pose: pose)

    if pose.eyes == .open || pose.eyes == .up {
      frame.eyeScaleY = loop(
        time + blinkSeed * 3, 3.6 + blinkSeed * 3, [(0, 1), (0.93, 1), (0.955, 0.08), (1, 1)])
    }
    let bobs = pose != .signedOut && pose != .rateLimited
    if bobs {
      frame.leftHandOffset.height = wave(time, 2.4, 0, -6)
      frame.rightHandOffset.height = wave(time + 1.2, 2.4, 0, -6)
    }

    switch pose {
    case .idle:
      breathe(&frame, time)

    case .loading:
      frame.ringRotation = 360 * phase(time, 1.3)
      frame.figureOffsetY = wave(time, 0.36, 0, -7)
      frame.leftLegRotation = wave(time, 0.72, 24, -24)
      frame.rightLegRotation = -frame.leftLegRotation
      frame.leftHandOffset.height = wave(time, 0.72, 8, -12)
      frame.rightHandOffset.height = wave(time + 0.36, 0.72, 8, -12)

    case .notFound:
      breathe(&frame, time)
      frame.rightHandOffset = .zero
      frame.eyeOffset.width = loop(
        time, 4,
        [(0, 0), (0.18, 0), (0.26, -4), (0.44, -4), (0.52, 4), (0.7, 4), (0.78, 0), (1, 0)])
      frame.eyeOffset.height = loop(
        time, 4, [(0, 0), (0.44, 0), (0.52, -1), (0.7, -1), (0.78, -3), (0.92, -3), (1, 0)])
      frame.questionOffsetY = wave(time, 1.6, 0, -6)
      frame.questionRotation = wave(time, 1.6, -6, 6)

    case .unreachable:
      breathe(&frame, time)
      frame.rightHandOffset = .zero
      frame.rightHandRotation = wave(time, 2.4, -8, 8)
      frame.sparkOpacity = phase(time, 0.7) < 0.5 ? 1 : 0.5

    case .offline:
      breathe(&frame, time)
      frame.cloudOffsetX = wave(time, 4, -6, 6)
      frame.drops = (0..<3).map { particle(time, 1.1, delay: Double($0) * 0.35, fadeIn: 0.2) }

    case .serverError:
      frame.figureRotation = loop(time, 1.6, [(0, 0), (0.25, -7), (0.75, 7), (1, 0)])
      let shiver = CGSize(width: 1 - 2 * abs(2 * phase(time, 0.18) - 1), height: 0)
      frame.leftHandOffset = shiver
      frame.rightHandOffset = shiver

    case .signedOut:
      breathe(&frame, time, period: 4.5)
      frame.zs = (0..<3).map { particle(time, 3, delay: Double($0), fadeIn: 0.2) }

    case .forbidden:
      breathe(&frame, time)
      frame.rightHandOffset = .zero

    case .rateLimited:
      frame.bodyScale = CGSize(width: wave(time, 0.5, 1, 1.04), height: wave(time, 0.5, 1, 0.95))

    case .maintenance:
      breathe(&frame, time)
      frame.ringRotation = 360 * phase(time, 6)
      frame.rightHandOffset = .zero
      frame.rightHandRotation = wave(time, 0.7, -14, 10)

    case .empty:
      breathe(&frame, time)
      frame.lockRotation = loop(
        time, 3, [(0, 0), (0.8, 0), (0.84, -10), (0.88, 9), (0.92, -6), (1, 0)])

    case .celebrate:
      let hop = min(time, celebrationDuration)
      let settled = ease(min(max((time - celebrationDuration) / celebrationSettle, 0), 1))
      frame.figureOffsetY = loop(hop, 0.8, [(0, 0), (0.45, -26), (1, 0)])
      frame.bodyScale = CGSize(
        width: loop(hop, 0.8, [(0, 1.1), (0.2, 0.95), (0.45, 1), (1, 1.1)]),
        height: loop(hop, 0.8, [(0, 0.9), (0.2, 1.07), (0.45, 1), (1, 0.9)]))
      frame.bodyScale.width += (1 - frame.bodyScale.width) * settled
      frame.bodyScale.height += (1 - frame.bodyScale.height) * settled
      frame.ringScale = wave(hop, 0.8, 1, 1.06)
      frame.leftHandOffset.height = wave(time, 0.5, 0, -6)
      frame.rightHandOffset.height = wave(time + 0.25, 0.5, 0, -6)
      frame.leftHandRotation = wave(time, 0.5, -18, 18)
      frame.rightHandRotation = wave(time + 0.25, 0.5, -18, 18)
      frame.sparkles = [0, 0.6, 1.1].map { time < $0 ? 0 : wave(time - $0, 1.8, 0, 1) }
      frame.confetti = (0..<confettiCount).map {
        var piece = particle(time, 1.9, delay: Double($0 % 8) * 0.22, fadeIn: 0.1)
        piece.opacity *= 1 - settled
        return piece
      }

    case .stuffed:
      break

    case .mood(let mood):
      animate(mood, &frame, time)
    }

    if pose.overlays.contains(.sweat) {
      frame.sweat = particle(time, 1.8, delay: 0, fadeIn: 0.15)
    }
    return frame
  }

  private static func animate(_ mood: RingoMood, _ frame: inout RingoFrame, _ time: Double) {
    let stance = mood.stance
    func stride(_ period: Double, lift: Double) {
      frame.leftLegRotation = wave(time, period, stance.leftLeg, -stance.leftLeg)
      frame.rightLegRotation = wave(time, period, stance.rightLeg, -stance.rightLeg)
      frame.figureOffsetY = stance.offsetY + wave(time, period / 2, 0, -lift)
      frame.leftHandOffset.height = wave(time, period, 4, -8)
      frame.rightHandOffset.height = wave(time + period / 2, period, 4, -8)
    }

    switch mood {
    case .lazy:
      breathe(&frame, time, period: 4.5)
      frame.leftHandOffset = .zero
      frame.rightHandOffset = .zero
      frame.zs = (0..<3).map { particle(time, 3, delay: Double($0), fadeIn: 0.2) }
    case .somewhatActive:
      breathe(&frame, time)
      stride(1.8, lift: 1)
    case .active:
      stride(1.1, lift: 3)
    case .goingStrong:
      stride(0.72, lift: 7)
    case .overboard:
      stride(0.6, lift: 6)
      frame.capeRotation = wave(time, 0.9, -5, 5)
      frame.sparkles = [0, 0.6, 1.1].map { time < $0 ? 0 : wave(time - $0, 1.8, 0, 1) }
    }
  }

  private static func breathe(_ frame: inout RingoFrame, _ time: Double, period: Double = 3.2) {
    frame.bodyScale = CGSize(
      width: wave(time, period, 1, 1.015), height: wave(time, period, 1, 1.035))
  }

  private static func phase(_ time: Double, _ period: Double) -> Double {
    let remainder = time.truncatingRemainder(dividingBy: period)
    return (remainder < 0 ? remainder + period : remainder) / period
  }

  private static func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }

  private static func wave(
    _ time: Double, _ period: Double, _ from: Double, _ to: Double
  ) -> Double {
    loop(time, period, [(0, from), (0.5, to), (1, from)])
  }

  /// Keyframe loop, eased separately between each pair of stops (as CSS does).
  private static func loop(
    _ time: Double, _ period: Double, _ stops: [(at: Double, value: Double)]
  ) -> Double {
    let position = phase(time, period)
    for (start, end) in zip(stops, stops.dropFirst()) where position <= end.at {
      let local = (position - start.at) / (end.at - start.at)
      return start.value + (end.value - start.value) * ease(local)
    }
    return stops.last?.value ?? 0
  }

  private static func particle(
    _ time: Double, _ period: Double, delay: Double, fadeIn: Double
  ) -> RingoParticle {
    guard time >= delay else { return RingoParticle(progress: 0, opacity: 0) }
    let progress = phase(time - delay, period)
    let opacity = progress < fadeIn ? progress / fadeIn : (1 - progress) / (1 - fadeIn)
    return RingoParticle(progress: progress, opacity: opacity)
  }
}

extension RingoMood {
  /// The still stance, which the walking and running loops swing around.
  fileprivate var stance: (lean: Double, offsetY: Double, leftLeg: Double, rightLeg: Double) {
    switch self {
    case .lazy: (-10, 0, 0, 0)
    case .somewhatActive: (0, 0, 10, -10)
    case .active: (4, 0, 24, -24)
    case .goingStrong: (8, -5, 46, -40)
    case .overboard: (10, -14, 52, -36)
    }
  }
}
