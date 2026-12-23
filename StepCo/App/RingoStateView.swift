import SwiftUI

struct RingoStateAction {
  let label: String
  let run: () -> Void
}

extension StepTrackingError {
  func action(openURL: OpenURLAction, retry: @escaping () -> Void) -> RingoStateAction? {
    switch self {
    case .authorizationDenied:
      RingoStateAction(label: "Open Settings") {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
      }
    case .unknown:
      RingoStateAction(label: "Try again", run: retry)
    case .healthDataUnavailable:
      nil
    }
  }
}

/// Full-area state with Ringo, for when there is nothing else to show.
struct RingoStateView: View {
  @Environment(\.colorScheme) private var scheme

  let pose: RingoPose
  let title: String
  let message: String
  let action: RingoStateAction?

  var body: some View {
    VStack(spacing: Spacing.m) {
      RingoView(pose: pose, size: 132)
        .padding(.bottom, Spacing.m)
      Text(title)
        .font(.title3.weight(.semibold))
      Text(message)
        .font(.subheadline)
        .foregroundStyle(.secondary)
      if let action {
        Button(action: action.run) {
          Text(action.label)
            .foregroundStyle(FamilyPalette.resolve(scheme).onAccent)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .padding(.top, Spacing.s)
      }
    }
    .multilineTextAlignment(.center)
    .padding(Spacing.xxl)
    .frame(maxWidth: .infinity)
    .accessibilityElement(children: .contain)
  }
}

/// Inline version for a failed refresh, so the steps already loaded stay on screen.
struct RefreshNotice: View {
  @Environment(\.colorScheme) private var scheme

  let title: String
  let message: String
  let action: RingoStateAction?

  var body: some View {
    let palette = FamilyPalette.resolve(scheme)

    VStack(alignment: .leading, spacing: Spacing.xs) {
      Text(title)
        .font(.subheadline.weight(.semibold))
      Text(message)
        .font(.footnote)
      if let action {
        Button(action.label, action: action.run)
          .font(.subheadline.weight(.semibold))
          .frame(minHeight: 44)
      }
    }
    .foregroundStyle(palette.warningFg)
    .tint(palette.warningFg)
    .padding(Spacing.m)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      palette.warningBg,
      in: RoundedRectangle(cornerRadius: CornerRadius.control, style: .continuous))
  }
}

#Preview("No permission") {
  RingoStateView(
    pose: StepTrackingError.authorizationDenied.ringoPose,
    title: StepTrackingError.authorizationDenied.title,
    message: StepTrackingError.authorizationDenied.displayMessage,
    action: RingoStateAction(label: "Open Settings") {})
}

#Preview("Unavailable") {
  RingoStateView(
    pose: StepTrackingError.healthDataUnavailable.ringoPose,
    title: StepTrackingError.healthDataUnavailable.title,
    message: StepTrackingError.healthDataUnavailable.displayMessage,
    action: nil)
}

#Preview("Unknown") {
  RingoStateView(
    pose: StepTrackingError.unknown("").ringoPose,
    title: StepTrackingError.unknown("").title,
    message: "The request timed out.",
    action: RingoStateAction(label: "Try again") {})
}
