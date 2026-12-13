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

  static let dayMonth: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "d MMM"
    return formatter
  }()
}

extension Int {
  var stepText: String {
    StepFormatters.integer.string(from: NSNumber(value: self)) ?? "\(self)"
  }
}

extension Double {
  var kilometerText: String {
    String(format: "%.2f km", locale: StepFormatters.posixLocale, self)
  }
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

  /// "Goal 10,000"
  var goalText: String {
    "Goal \(goal.targetSteps.stepText)"
  }
}

extension MonthlyActivity {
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

extension StepTrackingError {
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
