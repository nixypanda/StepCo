import SwiftUI

enum RingoPalette {
  static let tint = Color(hex: 0xA8F5A0)
  static let limb = Color(hex: 0x1C8E33)
  static let arc = Color(hex: 0x34CD51)
  static let ink = Color(hex: 0x1C202C)
  static let cheek = Color(hex: 0xFF8AAA)
  static let sneakerOutline = Color(hex: 0xD5DBE2)

  static let question = Color(hex: 0x1293D8)
  static let water = Color(hex: 0x7CC4FF)
  static let cloud = Color(hex: 0xB8C2CF)
  static let sleep = Color(hex: 0x5A6A9C)
  static let yellow = Color(hex: 0xFFC531)
  static let hatShade = Color(hex: 0xF0A500)
  static let steel = Color(hex: 0x8A94A6)
  static let keyhole = Color(hex: 0x7A5A00)
  static let prong = Color(hex: 0xB8C0CC)
  static let spark = Color(hex: 0xFFB020)
  static let cutlery = Color(hex: 0x9AA5B1)
  static let plateRim = Color(hex: 0x2CC5C9)
  static let plateWell = Color(hex: 0xE3F4F4)
  static let mat = Color(hex: 0xC27A3F)
  static let matEnd = Color(hex: 0xE0A06B)
  static let secondLap = Color(hex: 0x1F8F3A)
  static let headband = Color(hex: 0xFF6B8E)
  static let capeShade = Color(hex: 0xE24E74)
  static let beanbag = Color(hex: 0xB9A7DC)
  static let beanbagShade = Color(hex: 0x9F8BCB)
  static let speedLine = Color(hex: 0xB9C4BB)

  // The light shades of these fall below 3:1 on the dark plate.
  static func zzz(_ scheme: ColorScheme) -> Color {
    scheme == .dark ? Color(hex: 0x9DACDB) : sleep
  }
  static func cable(_ scheme: ColorScheme) -> Color {
    Color(hex: scheme == .dark ? 0x7C879B : 0x4A5160)
  }
  static func plug(_ scheme: ColorScheme) -> Color {
    Color(hex: scheme == .dark ? 0x8E98AD : 0x5B6375)
  }

  static func confetti(_ scheme: ColorScheme) -> [Color] {
    [yellow, Color(hex: 0xFF6B8E), Color(hex: 0x3CCFD6), arc, zzz(scheme)]
  }
}

extension GoalLevel {
  /// Same thresholds as `GoalLevel.level(steps:goal:)`, for a ready-made fraction.
  init(fraction: Double) {
    self = fraction >= 1 ? .met : fraction >= 0.5 ? .approachingGoal : .belowHalf
  }
}
