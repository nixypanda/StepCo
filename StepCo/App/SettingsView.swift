import ComposableArchitecture
import SwiftUI

struct SettingsView: View {
  @Environment(\.colorScheme) private var scheme
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  let store: StoreOf<SettingsFeature>

  @State private var isHistoryExpanded = false

  private var targetSteps: Binding<Int> {
    Binding(
      get: { store.currentTargetSteps },
      set: { store.send(.targetStepsChanged($0)) }
    )
  }

  private var targetStepper: some View {
    Stepper(value: targetSteps, in: StepGoal.validRange, step: 500) {
      LabeledContent("Target steps", value: targetSteps.wrappedValue.stepText)
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Group {
          Section {
            if dynamicTypeSize.isAccessibilitySize {
              VStack(alignment: .leading, spacing: Spacing.s) {
                Text("Target steps")
                Text(targetSteps.wrappedValue.stepText)
                  .foregroundStyle(.secondary)
                targetStepper.labelsHidden()
              }
            } else {
              targetStepper
            }
          }

          Section {
            DisclosureGroup(isExpanded: $isHistoryExpanded) {
              VStack(spacing: Spacing.m) {
                ForEach(store.state.displayPeriods()) { period in
                  GoalPeriodRow(period: period)
                }
              }
              .padding(.vertical, Spacing.s)
            } label: {
              Label("Target history", systemImage: "clock.arrow.circlepath")
            }
          }

          Section {
            Text("Changes apply from today onward.")
              .foregroundStyle(.secondary)
          }
        }
        .listRowBackground(FamilyPalette.resolve(scheme).card)
      }
      .scrollContentBackground(.hidden)
      .familyBackground()
      .navigationTitle("Settings")
    }
  }
}

private struct GoalPeriodRow: View {
  @Environment(\.colorScheme) private var scheme

  let period: GoalPeriod

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 0) {
      VStack(alignment: .leading, spacing: Spacing.xxs) {
        Text(title)
          .font(.subheadline)
        Text("\(period.goal.targetSteps.stepText) steps")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      Spacer()

      if period.isCurrent {
        Text("Current")
          .font(.caption.weight(.semibold))
          .foregroundStyle(GoalLevel.met.textColor(scheme: scheme))
      }
    }
  }

  private var title: String {
    if period.isCurrent {
      return "Current"
    }

    let end = period.endDate.map { Self.formattedDate($0.date) } ?? "Current"

    guard let startDate = period.startDate else {
      return "Before \(end)"
    }

    return "\(Self.formattedDate(startDate.date)) to \(end)"
  }

  private static func formattedDate(_ date: Date) -> String {
    StepFormatters.dayMonth.string(from: date)
  }
}

#Preview {
  SettingsView(
    store: Store(initialState: previewSettingsState()) {
      SettingsFeature()
    } withDependencies: {
      $0.settingsStorage = .previewValue
      $0.settingsSync = .previewValue
    }
  )
}

private func previewSettingsState() -> SettingsFeature.State {
  let now = Date()
  let history = GoalHistory.defaultInitial(now: now, calendar: .current)
  return SettingsFeature.State(
    history: history,
    currentGoal: history.current(now: now, calendar: .current).goal)
}
