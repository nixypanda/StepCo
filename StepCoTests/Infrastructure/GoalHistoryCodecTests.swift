import Foundation
import Testing

@testable import StepCo

struct GoalHistoryCodecTests {
  private func normalized(_ history: GoalHistory) -> GoalHistory {
    GoalHistory(snapshots: history.snapshots)
  }

  /// Both wire formats encode their documented shape and round-trip.
  @Test func encodeRoundTripsAndPinsWireShape() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 2, 1), 8_000),
    ])
    let expected = normalized(history)

    let newData = try #require(GoalHistoryCodec.encode(history))
    let object = try #require(JSONSerialization.jsonObject(with: newData) as? [String: Any])
    let snapshots = try #require(object["snapshots"] as? [[String: Any]])
    #expect(snapshots.count == 2)
    #expect((snapshots.first?["goal"] as? NSNumber)?.intValue == 7_500)
    #expect((snapshots.last?["goal"] as? NSNumber)?.intValue == 8_000)
    #expect(GoalHistoryCodec.decode(newData) == expected)

    let legacyData = try #require(GoalHistoryCodec.encodeLegacy(history))
    let array = try #require(JSONSerialization.jsonObject(with: legacyData) as? [[String: Any]])
    #expect(array.count == 2)
    #expect((array.first?["targetSteps"] as? NSNumber)?.intValue == 7_500)
    #expect((array.last?["targetSteps"] as? NSNumber)?.intValue == 8_000)
    #expect(array.first?["effectiveDate"] != nil)
    #expect(GoalHistoryCodec.decode(legacyData) == expected)
  }

  /// Hand-written historical literals decode and normalize in `.current`.
  @Test func decodeLiteralPayloads() throws {
    let newLiteral = #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":7500}]}"#
    let newInstant = Date(timeIntervalSinceReferenceDate: 788_950_800)
    let newDecoded = try #require(GoalHistoryCodec.decode(Data(newLiteral.utf8)))
    #expect(newDecoded.snapshots.count == 1)
    #expect(newDecoded.snapshots.first?.goal == .defaultGoal)
    #expect(
      newDecoded.snapshots.first?.effectiveDate
        == CalendarDay(newInstant, calendar: .current))
    #expect(
      newDecoded.snapshots.first?.effectiveDate.date
        == Calendar.current.startOfDay(for: newInstant))

    let legacyLiteral =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    let legacyDecoded = try #require(
      GoalHistoryCodec.decode(Data(legacyLiteral.utf8)))
    let legacyExpected = GoalHistory(snapshots: [
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)),
        goal: .defaultGoal),
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 791_596_800)),
        goal: Fixtures.goal(8_000)),
    ])
    #expect(legacyDecoded == legacyExpected)
    #expect(legacyDecoded.snapshots.map(\.goal.targetSteps) == [7_500, 8_000])

    let singleLiteral = #"[{"effectiveDate":788950800,"targetSteps":6000}]"#
    let single = try #require(GoalHistoryCodec.decode(Data(singleLiteral.utf8)))
    #expect(single.snapshots.count == 1)
    #expect(single.snapshots.first?.goal == Fixtures.goal(6_000))
    #expect(
      single.snapshots.first?.effectiveDate
        == CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)))
  }

  /// Empty new object and legacy empty array both mean "no stored history".
  @Test func decodeEmptyPayloadsReturnNil() {
    #expect(GoalHistoryCodec.decode(Data(#"{"snapshots":[]}"#.utf8)) == nil)
    #expect(GoalHistoryCodec.decode(Data("[]".utf8)) == nil)
  }

  /// Unsorted and duplicate-day payloads normalize to midnight and keep last-wins.
  @Test func decodeUnsortedAndDuplicateDaysNormalizeLastWins() throws {
    let calendar = Calendar.current
    let morning = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 1)))
    let evening = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23)))
    let february = try #require(
      calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))
    let newLiteral =
      "{\"snapshots\":["
      + "{\"effectiveDate\":{\"date\":\(february.timeIntervalSinceReferenceDate)},\"goal\":8000},"
      + "{\"effectiveDate\":{\"date\":\(morning.timeIntervalSinceReferenceDate)},\"goal\":6000},"
      + "{\"effectiveDate\":{\"date\":\(evening.timeIntervalSinceReferenceDate)},\"goal\":9000}]}"
    let legacyLiteral =
      #"[{"effectiveDate":791596800,"targetSteps":8000},{"effectiveDate":788950800,"targetSteps":6000},{"effectiveDate":788950800,"targetSteps":9000}]"#
    let expected = GoalHistory(snapshots: [
      GoalSnapshot(
        effectiveDate: CalendarDay(evening, calendar: .current),
        goal: Fixtures.goal(9_000)),
      GoalSnapshot(
        effectiveDate: CalendarDay(february, calendar: .current),
        goal: Fixtures.goal(8_000)),
    ])

    let newDecoded = try #require(GoalHistoryCodec.decode(Data(newLiteral.utf8)))
    #expect(newDecoded == expected)
    #expect(newDecoded.snapshots.map(\.goal.targetSteps) == [9_000, 8_000])
    for snapshot in newDecoded.snapshots {
      #expect(
        snapshot.effectiveDate.date
          == Calendar.current.startOfDay(for: snapshot.effectiveDate.date))
    }

    let legacyDecoded = try #require(GoalHistoryCodec.decode(Data(legacyLiteral.utf8)))
    #expect(legacyDecoded.snapshots.map(\.goal.targetSteps) == [9_000, 8_000])
    #expect(
      legacyDecoded.snapshots.map(\.effectiveDate) == [
        CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)),
        CalendarDay(Date(timeIntervalSinceReferenceDate: 791_596_800)),
      ])
  }

  /// New-format out-of-range goals fail decode; legacy ones map to the default goal.
  @Test func decodeOutOfRangeGoals() throws {
    let newLiteral = #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":50001}]}"#
    #expect(GoalHistoryCodec.decode(Data(newLiteral.utf8)) == nil)

    let legacyLiteral = #"[{"effectiveDate":788950800,"targetSteps":999}]"#
    let decoded = try #require(GoalHistoryCodec.decode(Data(legacyLiteral.utf8)))
    #expect(decoded.snapshots.map(\.goal) == [.defaultGoal])
  }

  @Test func decodeCorruptDataReturnsNil() {
    #expect(GoalHistoryCodec.decode(Data("invalid".utf8)) == nil)
    #expect(GoalHistoryCodec.decode(Data("{}".utf8)) == nil)
    #expect(GoalHistoryCodec.decode(Data()) == nil)
  }
}
