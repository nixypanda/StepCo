import SwiftUI

/// A neutral rounded placeholder block for non-text skeleton parts.
struct SkeletonBlock: View {
  var width: CGFloat? = nil
  var height: CGFloat
  var cornerRadius: CGFloat = CornerRadius.small

  var body: some View {
    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
      .fill(.quaternary)
      .frame(width: width, height: height)
  }
}

private struct SkeletonPulse: ViewModifier {
  private static let halfCycle = Motion.shimmer / 2

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var dimmed = false

  func body(content: Content) -> some View {
    content
      .opacity(dimmed ? 0.55 : 1)
      .onAppear {
        guard !reduceMotion else { return }
        // Per-card pulse phase may drift; accepted for a transient state.
        withAnimation(.easeInOut(duration: Self.halfCycle).repeatForever(autoreverses: true)) {
          dimmed = true
        }
      }
  }
}

extension View {
  /// Placeholder look: redacted text, gentle pulse, one "Loading" a11y element.
  func skeleton() -> some View {
    self
      .redacted(reason: .placeholder)
      .modifier(SkeletonPulse())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Loading")
  }
}
