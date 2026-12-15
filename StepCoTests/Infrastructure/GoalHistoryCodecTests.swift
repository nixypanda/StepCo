import XCTest

@testable import StepCo

final class GoalHistoryCodecTests: XCTestCase {
  private func normalized(_ history: GoalHistory) -> GoalHistory {
    GoalHistory(snapshots: history.snapshots)
  }

  /// Both wire formats encode their documented shape and round-trip.
  func testEncodeRoundTripsAndPinsWireShape() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 2, 1), 8_000),
    ])
    let expected = normalized(history)

    let newData = try XCTUnwrap(GoalHistoryCodec.encode(history))
    let object = try XCTUnwrap(JSONSerialization.jsonObject(with: newData) as? [String: Any])
    let snapshots = try XCTUnwrap(object["snapshots"] as? [[String: Any]])
    XCTAssertEqual(snapshots.count, 2)
    XCTAssertEqual((snapshots.first?["goal"] as? NSNumber)?.intValue, 7_500)
    XCTAssertEqual((snapshots.last?["goal"] as? NSNumber)?.intValue, 8_000)
    XCTAssertEqual(GoalHistoryCodec.decode(newData), expected)

    let legacyData = try XCTUnwrap(GoalHistoryCodec.encodeLegacy(history))
    let array = try XCTUnwrap(JSONSerialization.jsonObject(with: legacyData) as? [[String: Any]])
    XCTAssertEqual(array.count, 2)
    XCTAssertEqual((array.first?["targetSteps"] as? NSNumber)?.intValue, 7_500)
    XCTAssertEqual((array.last?["targetSteps"] as? NSNumber)?.intValue, 8_000)
    XCTAssertNotNil(array.first?["effectiveDate"])
    XCTAssertEqual(GoalHistoryCodec.decode(legacyData), expected)
  }

  /// Hand-written historical literals decode and normalize in `.current`.
  func testDecodeLiteralPayloads() throws {
    let newLiteral = #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":7500}]}"#
    let newInstant = Date(timeIntervalSinceReferenceDate: 788_950_800)
    let newDecoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(newLiteral.utf8)))
    XCTAssertEqual(newDecoded.snapshots.count, 1)
    XCTAssertEqual(newDecoded.snapshots.first?.goal, .defaultGoal)
    XCTAssertEqual(
      newDecoded.snapshots.first?.effectiveDate,
      CalendarDay(newInstant, calendar: .current))
    XCTAssertEqual(
      newDecoded.snapshots.first?.effectiveDate.date,
      Calendar.current.startOfDay(for: newInstant))

    let legacyLiteral =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    let legacyDecoded = try XCTUnwrap(
      GoalHistoryCodec.decode(Data(legacyLiteral.utf8)))
    let legacyExpected = GoalHistory(snapshots: [
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)),
        goal: .defaultGoal),
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 791_596_800)),
        goal: Fixtures.goal(8_000)),
    ])
    XCTAssertEqual(legacyDecoded, legacyExpected)
    XCTAssertEqual(legacyDecoded.snapshots.map(\.goal.targetSteps), [7_500, 8_000])

    let singleLiteral = #"[{"effectiveDate":788950800,"targetSteps":6000}]"#
    let single = try XCTUnwrap(GoalHistoryCodec.decode(Data(singleLiteral.utf8)))
    XCTAssertEqual(single.snapshots.count, 1)
    XCTAssertEqual(single.snapshots.first?.goal, Fixtures.goal(6_000))
    XCTAssertEqual(
      single.snapshots.first?.effectiveDate,
      CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)))
  }

  /// Empty new object and legacy empty array both mean "no stored history".
  func testDecodeEmptyPayloadsReturnNil() {
    XCTAssertNil(GoalHistoryCodec.decode(Data(#"{"snapshots":[]}"#.utf8)))
    XCTAssertNil(GoalHistoryCodec.decode(Data("[]".utf8)))
  }

  /// Unsorted and duplicate-day payloads normalize to midnight and keep last-wins.
  func testDecodeUnsortedAndDuplicateDaysNormalizeLastWins() throws {
    let calendar = Calendar.current
    let morning = try XCTUnwrap(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 1)))
    let evening = try XCTUnwrap(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23)))
    let february = try XCTUnwrap(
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

    let newDecoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(newLiteral.utf8)))
    XCTAssertEqual(newDecoded, expected)
    XCTAssertEqual(newDecoded.snapshots.map(\.goal.targetSteps), [9_000, 8_000])
    for snapshot in newDecoded.snapshots {
      XCTAssertEqual(
        snapshot.effectiveDate.date,
        Calendar.current.startOfDay(for: snapshot.effectiveDate.date))
    }

    let legacyDecoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(legacyLiteral.utf8)))
    XCTAssertEqual(legacyDecoded.snapshots.map(\.goal.targetSteps), [9_000, 8_000])
    XCTAssertEqual(
      legacyDecoded.snapshots.map(\.effectiveDate),
      [
        CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)),
        CalendarDay(Date(timeIntervalSinceReferenceDate: 791_596_800)),
      ])
  }

  /// New-format out-of-range goals fail decode; legacy ones map to the default goal.
  func testDecodeOutOfRangeGoals() throws {
    let newLiteral = #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":50001}]}"#
    XCTAssertNil(GoalHistoryCodec.decode(Data(newLiteral.utf8)))

    let legacyLiteral = #"[{"effectiveDate":788950800,"targetSteps":999}]"#
    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(legacyLiteral.utf8)))
    XCTAssertEqual(decoded.snapshots.map(\.goal), [.defaultGoal])
  }

  func testDecodeCorruptDataReturnsNil() {
    XCTAssertNil(GoalHistoryCodec.decode(Data("invalid".utf8)))
    XCTAssertNil(GoalHistoryCodec.decode(Data("{}".utf8)))
    XCTAssertNil(GoalHistoryCodec.decode(Data()))
  }
}
