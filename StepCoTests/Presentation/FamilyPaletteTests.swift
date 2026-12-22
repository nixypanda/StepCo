import SwiftUI
import Testing

@testable import StepCo

struct FamilyPaletteTests {
  private func hexes(_ palette: FamilyPalette) -> [UInt32] {
    [
      palette.paper, palette.card, palette.plate, palette.inset, palette.track, palette.divider,
      palette.text2, palette.muted, palette.accentInk, palette.accentSoft,
      palette.onAccent, palette.warningFg, palette.warningBg,
    ].map(\.rgbHex)
  }

  @Test func lightMatchesDesignSpec() {
    #expect(
      hexes(.resolve(.light)) == [
        0xF4F2ED, 0xFFFFFF, 0xFBFAF6, 0xF0EEE8, 0xE6E3DC, 0xE3E0D8, 0x4A504C, 0x626862, 0x156A26,
        0xE3F5DF, 0xFFFFFF, 0x7A4F00, 0xFFF6E0,
      ])
  }

  @Test func darkMatchesDesignSpec() {
    #expect(
      hexes(.resolve(.dark)) == [
        0x121614, 0x1C221F, 0xF8F6F1, 0x232A26, 0x2F3833, 0x2B332E, 0xC4C9C4, 0xA6ADA6, 0x7ADB8B,
        0x1B3A22, 0x121614, 0xF5C878, 0x3C3016,
      ])
  }
}
