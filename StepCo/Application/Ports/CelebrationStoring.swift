import Foundation

protocol CelebrationStoring: Sendable {
  func lastCelebratedDay() -> CalendarDay?
  func record(_ day: CalendarDay)
}
