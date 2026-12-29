import Testing

@testable import StepCo

final class WidgetSkyTests {
  @Test func skyFollowsRingosMood() {
    let cases: [(fraction: Double, sky: WidgetSky)] = [
      (0, .dusk), (0.24, .dusk), (0.25, .leaf), (1.49, .leaf), (1.5, .gold),
    ]
    for entry in cases {
      #expect(WidgetSky(mood: RingoMood(fraction: entry.fraction)) == entry.sky, "\(entry)")
    }
  }
}
