import SwiftUI

extension Color {
  init(hex: UInt32) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255)
  }
}

/// Family neutrals plus StepCo's Leaf accent shades.
///
/// Code constants rather than asset-catalog colours because the widget targets have no catalog.
struct FamilyPalette: Sendable {
  let paper: Color
  let card: Color
  let plate: Color
  let inset: Color
  let track: Color
  let divider: Color
  let text2: Color
  let muted: Color
  let accentInk: Color
  let accentSoft: Color
  let onAccent: Color
  let warningFg: Color
  let warningBg: Color

  static let light = FamilyPalette(
    paper: Color(hex: 0xF4F2ED),
    card: Color(hex: 0xFFFFFF),
    plate: Color(hex: 0xFBFAF6),
    inset: Color(hex: 0xF0EEE8),
    track: Color(hex: 0xE6E3DC),
    divider: Color(hex: 0xE3E0D8),
    text2: Color(hex: 0x4A504C),
    muted: Color(hex: 0x626862),
    accentInk: Color(hex: 0x156A26),
    accentSoft: Color(hex: 0xE3F5DF),
    onAccent: Color(hex: 0xFFFFFF),
    warningFg: Color(hex: 0x7A4F00),
    warningBg: Color(hex: 0xFFF6E0))

  static let dark = FamilyPalette(
    paper: Color(hex: 0x121614),
    card: Color(hex: 0x1C221F),
    plate: Color(hex: 0xF8F6F1),
    inset: Color(hex: 0x232A26),
    track: Color(hex: 0x2F3833),
    divider: Color(hex: 0x2B332E),
    text2: Color(hex: 0xC4C9C4),
    muted: Color(hex: 0xA6ADA6),
    accentInk: Color(hex: 0x7ADB8B),
    accentSoft: Color(hex: 0x1B3A22),
    onAccent: Color(hex: 0x121614),
    warningFg: Color(hex: 0xF5C878),
    warningBg: Color(hex: 0x3C3016))

  static func resolve(_ scheme: ColorScheme) -> FamilyPalette {
    scheme == .dark ? .dark : .light
  }
}

private struct FamilyBackground: ViewModifier {
  @Environment(\.colorScheme) private var scheme

  func body(content: Content) -> some View {
    content.background(FamilyPalette.resolve(scheme).paper.ignoresSafeArea())
  }
}

extension View {
  func familyBackground() -> some View {
    modifier(FamilyBackground())
  }
}
