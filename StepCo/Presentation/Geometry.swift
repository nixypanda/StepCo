import CoreGraphics

/// The Co family spacing scale (design-spec.md §5).
enum Spacing {
  static let xxs: CGFloat = 2
  static let xs: CGFloat = 4
  static let s: CGFloat = 8
  static let m: CGFloat = 12
  static let l: CGFloat = 16
  static let xxl: CGFloat = 24
}

/// Corner radii by role (design-spec.md §5).
enum CornerRadius {
  /// Chart bars, thumbnails and small nested blocks.
  static let small: CGFloat = 8
  /// Inputs and inline notices.
  static let control: CGFloat = 12
  static let card: CGFloat = 16
  static let plateSmall: CGFloat = 20
  static let plateLarge: CGFloat = 28
}
