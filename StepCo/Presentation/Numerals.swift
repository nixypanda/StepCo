import SwiftUI

extension View {
  /// Rounded, fixed-width digits so a changing metric doesn't shift its neighbours.
  func numeral(_ style: Font.TextStyle, weight: Font.Weight = .bold) -> some View {
    font(.system(style, design: .rounded, weight: weight)).monospacedDigit()
  }

  func eyebrow() -> some View {
    font(.caption.weight(.semibold)).textCase(.uppercase).tracking(0.5)
  }
}

struct HeroNumeral: View {
  @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 52
  let text: String

  init(_ text: String) {
    self.text = text
  }

  var body: some View {
    Text(text)
      .font(.system(size: size, weight: .bold, design: .rounded))
      .monospacedDigit()
      .lineLimit(1)
      .minimumScaleFactor(0.5)
  }
}
