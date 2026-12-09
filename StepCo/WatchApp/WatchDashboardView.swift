import ComposableArchitecture
import SwiftUI

struct WatchDashboardView: View {
  let store: StoreOf<AppFeature>

  var body: some View {
    let summary = store.steps.today

    ZStack {
      summary.level.color
        .opacity(0.16)
        .ignoresSafeArea()

      VStack(alignment: .leading, spacing: 10) {
        Image(systemName: "figure.walk")
          .font(.title3)

        Text(summary.steps.stepText)
          .font(.system(.largeTitle, design: .rounded, weight: .bold))
          .minimumScaleFactor(0.65)
          .lineLimit(1)

        Text(summary.distanceKilometers.kilometerText)
          .font(.headline)

        ProgressView(value: summary.progress)
          .stepTint(summary.level)
      }
      .foregroundStyle(summary.level.color)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
      .padding(.horizontal, 18)
      .padding(.vertical, 12)
    }
    .ignoresSafeArea()
    .task {
      store.send(.task)
    }
  }
}

#Preview {
  WatchDashboardView(
    store: Store(initialState: AppFeature.State()) {
      AppFeature()
    } withDependencies: {
      $0.stepData = .previewValue
      $0.settingsStorage = .previewValue
      $0.snapshotCache = .previewValue
      $0.settingsSync = .previewValue
    }
  )
}
