import SwiftUI

/// Plays a waiting celebration once the view is actually on screen: the goal can be reached from
/// another tab or in the background.
private struct CelebrationPlayback: ViewModifier {
  @Environment(\.scenePhase) private var scenePhase
  @State private var isVisible = false

  let day: CalendarDay?
  @Binding var isPlaying: Bool
  let onFinished: () -> Void

  private var readyDay: CalendarDay? {
    isVisible && scenePhase == .active ? day : nil
  }

  func body(content: Content) -> some View {
    content
      .onAppear { isVisible = true }
      .onDisappear { isVisible = false }
      .sensoryFeedback(.success, trigger: isPlaying) { _, isPlaying in isPlaying }
      .task(id: readyDay) {
        // Reopening the app on a new day clears the old celebration, which cancels this task.
        // The pause lets that happen before anything plays or is announced.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        guard readyDay != nil else {
          isPlaying = false
          return
        }
        isPlaying = true
        AccessibilityNotification.Announcement("Goal reached").post()
        try? await Task.sleep(
          for: .seconds(RingoMotion.celebrationDuration + RingoMotion.celebrationSettle))
        guard !Task.isCancelled else { return }
        isPlaying = false
        onFinished()
      }
  }
}

extension View {
  func celebrationPlayback(
    day: CalendarDay?, isPlaying: Binding<Bool>, onFinished: @escaping () -> Void
  ) -> some View {
    modifier(CelebrationPlayback(day: day, isPlaying: isPlaying, onFinished: onFinished))
  }
}
