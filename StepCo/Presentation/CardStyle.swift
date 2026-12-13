import SwiftUI

enum CardStyle {
  static let cornerRadius: CGFloat = 20
  static let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
}

extension View {
  /// Soft tinted card background with iOS continuous (squircle) corners.
  func cardBackground(_ tint: Color) -> some View {
    background(tint.opacity(0.08), in: CardStyle.shape)
  }
}
