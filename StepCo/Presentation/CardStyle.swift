import SwiftUI

enum CardStyle {
  static let shape = RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
}

private struct CardBackground: ViewModifier {
  @Environment(\.colorScheme) private var scheme
  let level: GoalLevel?

  func body(content: Content) -> some View {
    content.background {
      CardStyle.shape
        .fill(FamilyPalette.resolve(scheme).card)
        .overlay {
          if let level {
            CardStyle.shape.fill(level.color(scheme: scheme).opacity(scheme == .dark ? 0.08 : 0.12))
          }
        }
    }
  }
}

extension View {
  func cardBackground(tint level: GoalLevel? = nil) -> some View {
    modifier(CardBackground(level: level))
  }
}
