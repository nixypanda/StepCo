import SwiftUI

/// A thicker, fully rounded linear progress bar that still renders through
/// `ProgressView` and follows the environment tint (`.stepTint(_:)`).
struct CapsuleProgressViewStyle: ProgressViewStyle {
  var height: CGFloat = 12

  func makeBody(configuration: Configuration) -> some View {
    let fraction = min(max(configuration.fractionCompleted ?? 0, 0), 1)

    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .firstTextBaseline) {
        configuration.label
        Spacer(minLength: 8)
        configuration.currentValueLabel
      }

      GeometryReader { proxy in
        ZStack(alignment: .leading) {
          Capsule().fill(.tint.opacity(0.2))
          if fraction > 0 {
            Capsule()
              .fill(.tint)
              // never narrower than the bar is tall, so a tiny value is still a pill
              .frame(width: max(proxy.size.width * fraction, height))
          }
        }
      }
      .frame(height: height)
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(Text("\(Int((fraction * 100).rounded())) percent"))
  }
}

extension ProgressViewStyle where Self == CapsuleProgressViewStyle {
  static var capsule: CapsuleProgressViewStyle { CapsuleProgressViewStyle() }
}
