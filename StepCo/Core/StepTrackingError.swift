import Foundation

enum StepTrackingError: Error, Equatable, Sendable {
  case healthDataUnavailable
  case authorizationDenied
  case unknown(String)
}
