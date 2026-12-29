import Foundation

enum StepFormatters {
  static let posixLocale = Locale(identifier: "en_US_POSIX")

  static let monthTitle: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "MMM yyyy"
    return formatter
  }()

  static let dayNumber: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "d"
    return formatter
  }()

  static let weekdaySymbol: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "EEEEE"
    return formatter
  }()

  static let integer: NumberFormatter = {
    let formatter = NumberFormatter()
    formatter.numberStyle = .decimal
    formatter.locale = posixLocale
    // `en_US_POSIX` otherwise suppresses grouping ("7500"); keep the
    // en-locale user-visible grouping ("7,500").
    formatter.usesGroupingSeparator = true
    return formatter
  }()

  static let selectedDay: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
    return formatter
  }()

  static let fullDay: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
    return formatter
  }()

  static let dayMonthYear: DateFormatter = {
    let formatter = DateFormatter()
    formatter.setLocalizedDateFormatFromTemplate("dMMMyyyy")
    return formatter
  }()
}

extension Int {
  var stepText: String {
    StepFormatters.integer.string(from: NSNumber(value: self)) ?? "\(self)"
  }

  /// "860", "7.2k", "10k"
  var compactStepsText: String {
    guard self >= 1_000 else { return "\(self)" }
    // Rounded down, so 9,950 steps don't read as a reached 10k goal.
    let tenths = self / 100
    return tenths % 10 == 0 ? "\(tenths / 10)k" : "\(tenths / 10).\(tenths % 10)k"
  }
}

extension Double {
  var kilometerText: String {
    String(format: "%.2f km", locale: StepFormatters.posixLocale, self)
  }
}

extension CachedStepSnapshot {
  static let staleTitle = "No steps yet today"
}

extension DailyActivity {
  var shortStepsText: String {
    if steps >= 1_000 {
      return "\(steps / 1_000)k"
    }

    return "\(steps)"
  }

  /// "4,500 to go", "Goal reached", or "Goal reached · +1,230".
  var goalStatusText: String {
    guard goal.targetSteps > 0 else { return "No goal set" }
    if remainingSteps > 0 {
      return "\(remainingSteps.stepText) to go"
    }
    let surplus = steps - goal.targetSteps
    return surplus > 0 ? "Goal reached · +\(surplus.stepText)" : "Goal reached"
  }

  /// Shorter wording for widgets: "+1,240 over goal" rather than "Goal reached · +1,240".
  var compactGoalStatusText: String {
    let surplus = steps - goal.targetSteps
    return surplus > 0 ? "+\(surplus.stepText) over goal" : goalStatusText
  }

  var goalFraction: Double {
    goal.targetSteps > 0 ? Double(steps) / Double(goal.targetSteps) : 0
  }

  /// "6,240 steps, 3,760 to go, goal 10,000"
  var accessibilitySummary: String {
    "\(steps.stepText) steps, \(goalStatusText), goal \(goal.targetSteps.stepText)"
  }

  /// For a day whose steps haven't been read yet.
  var unknownAccessibilitySummary: String {
    "Steps not loaded yet, goal \(goal.targetSteps.stepText)"
  }

  /// "Goal 10,000"
  var goalText: String {
    "Goal \(goal.targetSteps.stepText)"
  }
}

extension GoalPeriod {
  /// "Before 1 Jan 2026", "1 Jan 2026 to 20 May 2026", "Current", or "From 21 May 2026".
  var title: String {
    guard !isCurrent else { return "Current" }
    guard let endDate else {
      return startDate.map { "From \(StepFormatters.dayMonthYear.string(from: $0.date))" } ?? ""
    }
    let end = StepFormatters.dayMonthYear.string(from: endDate.date)
    guard let startDate else { return "Before \(end)" }
    return "\(StepFormatters.dayMonthYear.string(from: startDate.date)) to \(end)"
  }
}

extension MonthlyActivity {
  var goalReachedDays: Int {
    days.count { $0.level == .met }
  }

  /// "Goal reached on 6 days"; nil when there were none.
  var goalReachedText: String? {
    switch goalReachedDays {
    case 0: nil
    case 1: "Goal reached on 1 day"
    default: "Goal reached on \(goalReachedDays) days"
    }
  }

  func leadingBlankCount(calendar: Calendar = .current) -> Int {
    guard let first = days.first else { return 0 }
    let weekday = calendar.component(.weekday, from: first.day.date)
    return (weekday - calendar.firstWeekday + 7) % 7
  }

  func weekdaySymbols(calendar: Calendar = .current) -> [String] {
    let symbols = calendar.veryShortStandaloneWeekdaySymbols
    let start = calendar.firstWeekday - 1
    return Array(symbols[start...] + symbols[..<start])
  }
}

enum HealthAccessHint {
  static let title = "No steps found"
  static let message =
    "If you've been walking, check Health access: open the Health app, tap your picture, "
    + "then Apps, then StepCo."
  static let watchMessage = "No steps found. Check Health access on your iPhone."
}

extension StepTrackingError {
  var title: String {
    switch self {
    case .healthDataUnavailable: "Health data unavailable"
    case .authorizationDenied: "Steps need permission"
    case .unknown: "Couldn't load steps"
    }
  }

  var ringoPose: RingoPose {
    switch self {
    case .healthDataUnavailable: .unreachable
    case .authorizationDenied: .forbidden
    case .unknown: .serverError
    }
  }

  var displayMessage: String {
    switch self {
    case .healthDataUnavailable:
      "Health data is unavailable on this device."
    case .authorizationDenied:
      "StepCo needs Health access for steps and walking distance."
    case .unknown(let message):
      message
    }
  }
}
