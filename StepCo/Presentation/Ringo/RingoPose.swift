import CoreGraphics

/// The 13 poses shared by CalCo, StepCo and StretchCo (ringo-spec §3), with StepCo's values,
/// plus StepCo's own step-progress moods.
enum RingoPose: Hashable, Sendable {
  case idle, loading, notFound, unreachable, offline, serverError, signedOut
  case forbidden, rateLimited, maintenance, empty, celebrate, stuffed
  case mood(RingoMood)

  static let shared: [RingoPose] = [
    .idle, .loading, .notFound, .unreachable, .offline, .serverError, .signedOut, .forbidden,
    .rateLimited, .maintenance, .empty, .celebrate, .stuffed,
  ]
}

/// StepCo only: how active Ringo looks for today's share of the goal.
enum RingoMood: CaseIterable, Sendable {
  case lazy, somewhatActive, active, goingStrong, overboard

  init(fraction: Double) {
    self =
      switch fraction {
      case ..<0.25: .lazy
      case ..<0.6: .somewhatActive
      case ..<1: .active
      case ..<1.5: .goingStrong
      default: .overboard
      }
  }
}

enum RingoRing: Equatable, Sendable {
  case decorative
  case progress(Double)
}

enum RingoBody: Equatable, Sendable {
  case normal
  case fat(Double)
}

enum RingoEyes: Sendable { case open, closed, happy, x, squeeze, up, sunglasses }
enum RingoMouth: Sendable { case smile, big, chew, o, wobbly, flat }
enum RingoRingMode: Sendable { case progress, full, broken, dim }
enum RingoProp: Sendable { case fork, plug, wrench, plate, palm }
enum RingoOverlay: Sendable {
  case question, sweat, cloud, zzz, hat, lock, rolledMat, sparkles, confetti
  case headband, beanbag, cape, speedLines
}

extension RingoPose {
  var eyes: RingoEyes {
    switch self {
    case .idle, .notFound, .unreachable, .forbidden, .maintenance: .open
    case .loading, .celebrate: .happy
    case .offline, .empty: .up
    case .serverError: .x
    case .signedOut, .stuffed: .closed
    case .rateLimited: .squeeze
    case .mood(.lazy): .closed
    case .mood(.somewhatActive), .mood(.active): .open
    case .mood(.goingStrong): .happy
    case .mood(.overboard): .sunglasses
    }
  }

  var mouth: RingoMouth {
    switch self {
    case .idle, .maintenance, .empty: .smile
    case .loading, .celebrate: .big
    case .notFound, .unreachable, .offline, .stuffed: .wobbly
    case .serverError, .signedOut, .rateLimited: .o
    case .forbidden: .flat
    case .mood(.lazy), .mood(.somewhatActive): .smile
    case .mood(.active), .mood(.goingStrong), .mood(.overboard): .big
    }
  }

  var ringMode: RingoRingMode {
    switch self {
    case .unreachable, .offline, .signedOut: .dim
    case .serverError: .broken
    case .celebrate: .full
    default: .progress
    }
  }

  /// Hand origins in the 200 × 200 canvas; left and right are the viewer's.
  var hands: (left: CGPoint, right: CGPoint) {
    func at(_ lx: CGFloat, _ ly: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> (CGPoint, CGPoint) {
      (CGPoint(x: lx, y: ly), CGPoint(x: rx, y: ry))
    }
    return switch self {
    case .idle, .loading: at(24, 132, 176, 132)
    case .notFound: at(24, 132, 150, 74)
    case .unreachable: at(24, 132, 174, 128)
    case .offline: at(26, 140, 174, 140)
    case .serverError: at(58, 122, 142, 122)
    case .signedOut: at(30, 146, 170, 146)
    case .forbidden: at(24, 132, 164, 60)
    case .rateLimited: at(74, 160, 126, 160)
    case .maintenance: at(24, 132, 176, 126)
    case .empty: at(24, 132, 176, 118)
    case .celebrate: at(34, 50, 166, 50)
    case .stuffed: at(40, 150, 160, 150)
    case .mood(.lazy): at(60, 146, 146, 146)
    case .mood(.somewhatActive): at(24, 128, 176, 136)
    case .mood(.active): at(26, 142, 174, 112)
    case .mood(.goingStrong): at(30, 150, 172, 92)
    case .mood(.overboard): at(30, 140, 178, 56)
    }
  }

  var rightHandProp: RingoProp? {
    switch self {
    case .unreachable: .plug
    case .forbidden: .palm
    case .maintenance: .wrench
    default: nil
    }
  }

  var overlays: [RingoOverlay] {
    switch self {
    case .notFound: [.question]
    case .offline: [.cloud]
    case .serverError, .rateLimited, .stuffed: [.sweat]
    case .signedOut: [.zzz]
    case .maintenance: [.hat]
    case .empty: [.lock]
    case .celebrate: [.confetti, .sparkles]
    case .mood(.lazy): [.beanbag, .zzz]
    case .mood(.active): [.speedLines]
    case .mood(.goingStrong): [.speedLines, .headband]
    case .mood(.overboard): [.cape, .headband, .sparkles]
    default: []
    }
  }

  var isFallen: Bool { self == .stuffed }
  var isSeated: Bool { self == .mood(.lazy) }
}

enum RingoGeometry {
  static let canvas: CGFloat = 200
  static let ringCenter = CGPoint(x: 100, y: 104)
  static let ringRadius: CGFloat = 62
  static let ringWidth: CGFloat = 12
  static let ringOuterDiameter = 2 * ringRadius + ringWidth
  static let faceRadius: CGFloat = 46

  static func bodyScale(_ body: RingoBody) -> CGSize {
    guard case .fat(let amount) = body else { return CGSize(width: 1, height: 1) }
    let x = min(max(amount, 0), 1)
    return CGSize(width: 1 + 0.45 * x, height: 1 - 0.06 * x)
  }
}

struct RingoLayout: Equatable, Sendable {
  let showsHands: Bool
  let showsLegs: Bool
}
