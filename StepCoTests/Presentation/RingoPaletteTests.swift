import SwiftUI
import Testing

@testable import StepCo

struct RingoPaletteTests {
  private func hexes(_ scheme: ColorScheme) -> [UInt32] {
    [RingoPalette.zzz(scheme), RingoPalette.cable(scheme), RingoPalette.plug(scheme)].map(\.rgbHex)
  }

  @Test func propsMatchRingoSpec() {
    #expect(hexes(.light) == [0x5A6A9C, 0x4A5160, 0x5B6375])
    #expect(hexes(.dark) == [0x9DACDB, 0x7C879B, 0x8E98AD])
  }

  @Test(arguments: [ColorScheme.light, .dark])
  func confettiFollowsScheme(scheme: ColorScheme) {
    #expect(
      RingoPalette.confetti(scheme).last?.rgbHex == RingoPalette.zzz(scheme).rgbHex)
  }
}
