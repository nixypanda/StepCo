import XCTest

@testable import StepCo

/// Tests for `GoalHistoryCodec` (Infrastructure).
///
/// Landed API: `encode(_:) -> Data?` / `decode(_:) -> GoalHistory?`
/// (non-throwing, optional result) plus `encodeLegacy(_:) -> Data?` for the
/// old wire shape. New format is the synthesized
/// `GoalHistory` Codable: a top-level object `{"snapshots": [...]}` where
/// each snapshot is `{"effectiveDate": {"date": <Date double>}, "goal": <bare Int>}`
/// (`CalendarDay`'s synthesized Codable encodes its stored `date: Date`
/// property, so `effectiveDate` is a nested object, not a bare number;
/// StepGoal encodes as a bare Int and throws `DecodingError` on decode when
/// out of `StepGoal.validRange`). New-format decode renormalizes each
/// effective date into `.current` start-of-day (synthesized decode bypasses
/// `CalendarDay.init`), dedupes last-wins and sorts; an empty snapshot list
/// decodes to nil, matching the legacy `[]` -> nil rule.
///
/// Legacy format (pre-restructure persisted shape) is
/// `[{"effectiveDate": <Date double>, "targetSteps": <Int>}]`. Landed legacy
/// decoding maps each entry through `StepGoal(targetSteps:) ?? .defaultGoal`,
/// so an out-of-range legacy goal becomes `.defaultGoal` rather than failing
/// the whole decode (see `testDecodeLegacyOutOfRangeGoalMapsToDefaultGoal`).
final class GoalHistoryCodecTests: XCTestCase {
  // MUTATION: new format written as the legacy array, or `goal` encoded as an
  // object (`{"targetSteps": …}`) instead of a bare Int — the top-level
  // "snapshots" key and bare-Int assertions fail.
  func testEncodeDecodeRoundTripsNewObjectFormat() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 2, 1), 8_000),
    ])

    let data = try XCTUnwrap(GoalHistoryCodec.encode(history))

    let object = try XCTUnwrap(
      try JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertNotNil(object["snapshots"])
    let snapshots = try XCTUnwrap(object["snapshots"] as? [[String: Any]])
    XCTAssertEqual(snapshots.count, 2)
    XCTAssertEqual((snapshots.first?["goal"] as? NSNumber)?.intValue, 7_500)
    XCTAssertEqual((snapshots.last?["goal"] as? NSNumber)?.intValue, 8_000)

    // New-format decode renormalizes effective dates in `.current`
    // (F2); fixtures are UTC days, so the decoded history equals the
    // `.current`-normalized rebuild, not the UTC original verbatim.
    let expected = GoalHistory(snapshots: history.snapshots)
    XCTAssertEqual(GoalHistoryCodec.decode(data), expected)
  }

  // MUTATION: decoder rejects the new object shape (e.g. only the legacy
  // array branch), or the hand-written current-format literal drifts from
  // what `GoalHistoryCodec.encode` writes (`effectiveDate` as a nested
  // `{"date": …}` object), or new-format decode stays verbatim (synthesized
  // `CalendarDay` decode bypasses start-of-day normalization, so the codec
  // must rebuild through `GoalHistory(snapshots:)` in `.current`).
  func testDecodeNewObjectFormatLiteral() throws {
    // 788950800 s since 2001-01-01T00:00Z == 2026-01-01T09:00Z.
    let literal = #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":7500}]}"#
    let instant = Date(timeIntervalSinceReferenceDate: 788_950_800)

    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(literal.utf8)))

    XCTAssertEqual(decoded.snapshots.count, 1)
    XCTAssertEqual(decoded.snapshots.first?.goal, .defaultGoal)
    XCTAssertEqual(
      decoded.snapshots.first?.effectiveDate, CalendarDay(instant, calendar: .current))
    XCTAssertEqual(
      decoded.snapshots.first?.effectiveDate.date,
      Calendar.current.startOfDay(for: instant))
  }

  // MUTATION: empty new-format object decodes to an empty `GoalHistory`
  // instead of nil — `UserDefaultsGoalRepository.loadOrSeed` would then
  // never seed (legacy `[]` -> nil parity).
  func testDecodeNewFormatEmptySnapshotsReturnsNil() {
    XCTAssertNil(GoalHistoryCodec.decode(Data(#"{"snapshots":[]}"#.utf8)))
  }

  // MUTATION: new-format decode keeps stored order / first duplicate, or
  // leaves effective dates unnormalized (non-midnight instants survive).
  func testDecodeNewFormatUnsortedDuplicatesNormalizeLastWins() throws {
    // Unsorted; 2026-01-01 present twice at different times of day in
    // `.current` (01:00 and 23:00 local — last in array wins after
    // normalization to the same `.current` day). Instants are built from
    // `.current` components so same-day-ness holds in any host time zone.
    let calendar = Calendar.current
    let morning = try XCTUnwrap(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 1)))
    let evening = try XCTUnwrap(
      calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 23)))
    let february = try XCTUnwrap(
      calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))
    let literal =
      "{\"snapshots\":["
      + "{\"effectiveDate\":{\"date\":\(february.timeIntervalSinceReferenceDate)},\"goal\":8000},"
      + "{\"effectiveDate\":{\"date\":\(morning.timeIntervalSinceReferenceDate)},\"goal\":6000},"
      + "{\"effectiveDate\":{\"date\":\(evening.timeIntervalSinceReferenceDate)},\"goal\":9000}]}"

    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(literal.utf8)))

    let expected = GoalHistory(snapshots: [
      GoalSnapshot(
        effectiveDate: CalendarDay(evening, calendar: .current),
        goal: Fixtures.goal(9_000)),
      GoalSnapshot(
        effectiveDate: CalendarDay(february, calendar: .current),
        goal: Fixtures.goal(8_000)),
    ])
    XCTAssertEqual(decoded, expected)
    XCTAssertEqual(decoded.snapshots.map(\.goal.targetSteps), [9_000, 8_000])
    for snapshot in decoded.snapshots {
      XCTAssertEqual(
        snapshot.effectiveDate.date,
        Calendar.current.startOfDay(for: snapshot.effectiveDate.date))
    }
  }

  // MUTATION: `encodeLegacy` writes the new object shape (or wrong keys),
  // or legacy decode no longer round-trips back to the original history.
  func testEncodeLegacyDecodeRoundTrips() throws {
    let history = Fixtures.history([
      (Fixtures.day(2026, 1, 1), 7_500),
      (Fixtures.day(2026, 2, 1), 8_000),
    ])

    let data = try XCTUnwrap(GoalHistoryCodec.encodeLegacy(history))

    let array = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    XCTAssertEqual(array.count, 2)
    XCTAssertEqual((array.first?["targetSteps"] as? NSNumber)?.intValue, 7_500)
    XCTAssertEqual((array.last?["targetSteps"] as? NSNumber)?.intValue, 8_000)
    XCTAssertNotNil(array.first?["effectiveDate"])
    // Normalized round-trip: decode(encodeLegacy(h)) == h for normalized h
    // (fixtures are built in UTC; the legacy branch normalizes in `.current`,
    // so compare goals + normalized days via a `.current` rebuild).
    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(data))
    XCTAssertEqual(decoded.snapshots.map(\.goal), history.snapshots.map(\.goal))
    XCTAssertEqual(
      decoded.snapshots.map(\.effectiveDate),
      history.snapshots.map {
        CalendarDay($0.effectiveDate.date, calendar: .current)
      })
  }

  // MUTATION (legacy literal pin ported verbatim from the old suite): legacy
  // numeric-second dates no longer decode, or the `targetSteps` key is
  // misread. Landed legacy decoding normalizes each effective date to a
  // `CalendarDay` in `.current` (the 09:00 time-of-day does not survive,
  // unlike the old raw-array format), so the expectation is built through
  // the same normalization the codec applies.
  func testDecodeLegacyArrayLiteralWrittenByOldStore() throws {
    let legacyJSON =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#

    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(legacyJSON.utf8)))

    let expected = GoalHistory(snapshots: [
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)),
        goal: .defaultGoal),
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 791_596_800)),
        goal: Fixtures.goal(8_000)),
    ])
    XCTAssertEqual(decoded, expected)
    XCTAssertEqual(decoded.snapshots.map(\.goal.targetSteps), [7_500, 8_000])
  }

  // MUTATION: legacy `[]` decodes to an empty `GoalHistory` instead of nil —
  // `UserDefaultsGoalRepository.loadOrSeed` would then never seed.
  func testDecodeLegacyEmptyArrayReturnsNil() {
    XCTAssertNil(GoalHistoryCodec.decode(Data("[]".utf8)))
  }

  // MUTATION: single-element legacy payload dropped or mis-decoded.
  func testDecodeLegacySingleSnapshot() throws {
    let literal = #"[{"effectiveDate":788950800,"targetSteps":6000}]"#

    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(literal.utf8)))

    XCTAssertEqual(decoded.snapshots.count, 1)
    XCTAssertEqual(decoded.snapshots.first?.goal, Fixtures.goal(6_000))
    XCTAssertEqual(
      decoded.snapshots.first?.effectiveDate,
      CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)))
  }

  // MUTATION: legacy entries kept in stored order, or duplicate days keep
  // the first entry instead of the last.
  func testDecodeLegacyUnsortedAndDuplicateDaysNormalizesLastWins() throws {
    // Unsorted, with the 2026-01-01 day present twice (last entry wins).
    let literal =
      #"[{"effectiveDate":791596800,"targetSteps":8000},{"effectiveDate":788950800,"targetSteps":6000},{"effectiveDate":788950800,"targetSteps":9000}]"#

    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(literal.utf8)))

    let expected = GoalHistory(snapshots: [
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 788_950_800)),
        goal: Fixtures.goal(9_000)),
      GoalSnapshot(
        effectiveDate: CalendarDay(Date(timeIntervalSinceReferenceDate: 791_596_800)),
        goal: Fixtures.goal(8_000)),
    ])
    XCTAssertEqual(decoded, expected)
  }

  // DEVIATION (landed vs plan assumption): landed legacy decoding maps an
  // out-of-range legacy goal to `.defaultGoal`
  // (`StepGoal(targetSteps:) ?? .defaultGoal` in GoalHistoryCodec), it does
  // NOT fail the decode. This pins the landed behavior.
  func testDecodeLegacyOutOfRangeGoalMapsToDefaultGoal() throws {
    let literal = #"[{"effectiveDate":788950800,"targetSteps":999}]"#

    let decoded = try XCTUnwrap(GoalHistoryCodec.decode(Data(literal.utf8)))

    XCTAssertEqual(decoded.snapshots.map(\.goal), [.defaultGoal])
  }

  // MUTATION: the new-format out-of-range goal slips through (StepGoal's
  // throwing Decodable bypassed), producing a history with goal 50001, or
  // the legacy fallback "rescues" it into a default-goal history.
  func testDecodeNewFormatOutOfRangeGoalReturnsNil() {
    let literal = #"{"snapshots":[{"effectiveDate":{"date":788950800},"goal":50001}]}"#

    XCTAssertNil(GoalHistoryCodec.decode(Data(literal.utf8)))
  }

  // MUTATION: force-decodes/crashes, or returns a partial/empty history for
  // junk input instead of nil (repository must seed on nil).
  func testDecodeCorruptDataReturnsNil() {
    XCTAssertNil(GoalHistoryCodec.decode(Data("invalid".utf8)))
    XCTAssertNil(GoalHistoryCodec.decode(Data("{}".utf8)))
    XCTAssertNil(GoalHistoryCodec.decode(Data()))
  }
}
