import SwiftUI

/// The iOS widget's background, which follows Ringo's mood (`../co-design/ringo-spec.md`).
enum WidgetSky: Equatable, Sendable {
  case dusk, leaf, gold

  init(mood: RingoMood) {
    self =
      switch mood {
      case .lazy: .dusk
      case .somewhatActive, .active, .goingStrong: .leaf
      case .overboard: .gold
      }
  }

  func color(scheme: ColorScheme) -> Color {
    switch (self, scheme) {
    case (.dusk, .dark): Color(hex: 0x1E2540)
    case (.dusk, _): Color(hex: 0xD9DFEC)
    case (.leaf, .dark): Color(hex: 0x16361B)
    case (.leaf, _): Color(hex: 0xD3EDC9)
    case (.gold, .dark): Color(hex: 0x3D2C0C)
    case (.gold, _): Color(hex: 0xFFDD85)
    }
  }

  /// The usual dark track disappears against a coloured sky. The dark values keep every
  /// level's arc at 3:1 or more.
  func track(scheme: ColorScheme) -> Color {
    guard scheme == .dark else { return FamilyPalette.light.track }
    return switch self {
    case .dusk: Color(hex: 0x3F445A)
    case .leaf: Color(hex: 0x304C35)
    case .gold: Color(hex: 0x5C4C2C)
    }
  }

  static func moon(scheme: ColorScheme) -> Color {
    Color(hex: scheme == .dark ? 0xC9D2EE : 0x5A6A9C)
  }

  /// One colour for every day: today's progress already has its own on Ringo.
  static func bar(scheme: ColorScheme) -> Color {
    Color(hex: scheme == .dark ? 0x4CC862 : 0x1A8730)
  }
}
