import CoreGraphics
import Testing

@testable import StepCo

struct RingoMotionTests {
  private func frame(_ pose: RingoPose, _ time: Double) -> RingoFrame {
    RingoMotion.frame(pose: pose, time: time, blinkSeed: 0)
  }

  @Test(arguments: [0.0, 0.4, 1.1, 2.9])
  func loopsRepeatAtTheirOwnPeriod(time: Double) {
    let breathe = (frame(.idle, time).bodyScale, frame(.idle, time + 3.2).bodyScale)
    #expect(abs(breathe.0.width - breathe.1.width) < 1e-6)
    #expect(abs(breathe.0.height - breathe.1.height) < 1e-6)

    let bob = (frame(.idle, time).leftHandOffset, frame(.idle, time + 2.4).leftHandOffset)
    #expect(abs(bob.0.height - bob.1.height) < 1e-6)

    let first = time.truncatingRemainder(dividingBy: 0.8)
    let hop = (frame(.celebrate, first).figureOffsetY, frame(.celebrate, first + 0.8).figureOffsetY)
    #expect(abs(hop.0 - hop.1) < 1e-6)
  }

  @Test func loopsReachTheirSpecifiedExtremes() {
    #expect(abs(frame(.idle, 1.6).bodyScale.height - 1.035) < 1e-6)
    #expect(abs(frame(.idle, 1.2).leftHandOffset.height + 6) < 1e-6)
    #expect(abs(frame(.idle, 1.2).rightHandOffset.height) < 1e-6)
    #expect(abs(frame(.loading, 0.18).figureOffsetY + 7) < 1e-6)
    #expect(abs(frame(.celebrate, 0.36).figureOffsetY + 26) < 1e-6)
    #expect(abs(frame(.idle, 3.6 * 0.955).eyeScaleY - 0.08) < 1e-6)
  }

  @Test func loadingRingTurnsMonotonically() {
    let turns = stride(from: 0.0, to: 1.3, by: 0.05).map { frame(.loading, $0).ringRotation }
    #expect(zip(turns, turns.dropFirst()).allSatisfy { $0 < $1 })
  }

  @Test(arguments: RingoPose.shared)
  func keyFramesAreStill(pose: RingoPose) {
    let key = RingoMotion.keyFrame(pose: pose)
    #expect(key.ringRotation == 0)
    #expect(key.figureOffsetY == 0)
    #expect(key.confetti.isEmpty)
    #expect(key.zs.allSatisfy { $0.opacity == 1 })
    #expect(key.sparkles == [1, 1, 1])
  }

  @Test func celebratePoseRaisesHandsAndFillsTheRing() {
    #expect(RingoPose.celebrate.hands.left == CGPoint(x: 34, y: 50))
    #expect(RingoPose.celebrate.hands.right == CGPoint(x: 166, y: 50))
    #expect(RingoPose.celebrate.ringMode == .full)
    #expect(RingoMotion.keyFrame(pose: .celebrate).leftHandOffset == .zero)
  }

  @Test func celebrationEndsStandingStillWithTheConfettiGone() {
    let end = frame(
      .celebrate, RingoMotion.celebrationDuration + RingoMotion.celebrationSettle)
    #expect(abs(end.figureOffsetY) < 1e-6)
    #expect(abs(end.bodyScale.width - 1) < 1e-6 && abs(end.bodyScale.height - 1) < 1e-6)
    #expect(end.confetti.allSatisfy { $0.opacity < 1e-6 })
  }

  @Test(arguments: [
    (27.0, false, false), (28, false, true), (39, false, true), (40, true, true),
  ])
  func smallSizesDropLimbs(size: Double, hands: Bool, legs: Bool) {
    #expect(RingoView.layout(for: size) == RingoLayout(showsHands: hands, showsLegs: legs))
  }

  @Test func fatWidensTheBodyAndStuffedFallsOver() {
    let scale = RingoGeometry.bodyScale(.fat(0.5))
    #expect(abs(scale.width - 1.225) < 1e-9)
    #expect(abs(scale.height - 0.97) < 1e-9)
    #expect(RingoGeometry.bodyScale(.normal) == CGSize(width: 1, height: 1))
    #expect(RingoPose.shared.filter(\.isFallen) == [.stuffed])
  }

  @Test(arguments: [
    (0.0, RingoMood.lazy), (0.2499, .lazy), (0.25, .somewhatActive), (0.5999, .somewhatActive),
    (0.6, .active), (0.9999, .active), (1.0, .goingStrong), (1.4999, .goingStrong),
    (1.5, .overboard), (3.0, .overboard),
  ])
  func moodBoundaries(fraction: Double, mood: RingoMood) {
    #expect(RingoMood(fraction: fraction) == mood)
  }

  @Test(arguments: RingoMood.allCases)
  func moodKeyFramesDoNotSpinTheRing(mood: RingoMood) {
    #expect(RingoMotion.keyFrame(pose: .mood(mood)).ringRotation == 0)
    #expect(frame(.mood(mood), 0.4).ringRotation == 0)
  }
}
