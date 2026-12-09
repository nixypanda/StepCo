import XCTest

@testable import StepCo

/// Tests for the real `SettingsStorageClient.live(defaults:)` closures
/// (TEST_PLAN_1 §7 C1–C6 + TEST_PLAN_2 D1–D6/B27/B28), driven against a unique
/// per-test `UserDefaults(suiteName:)` removed in `tearDown` — never
/// `UserDefaults.standard`. On-disk contract pinned: key `"settingsHistory"`,
/// plain `JSONEncoder`/`JSONDecoder` `[StepSettingsSnapshot]` format (exactly
/// what the old `StepSettingsStore.persist()` wrote), and nil-on-missing/
/// undecodable/empty load semantics (CONTRACT §3).
final class SettingsStorageClientTests: XCTestCase {
  private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
  }

  private var suiteName: String!
  private var defaults: UserDefaults!
  private var client: SettingsStorageClient!

  override func setUpWithError() throws {
    try super.setUpWithError()
    suiteName = "com.nixypanda.StepCo.SettingsStorageClientTests.\(UUID().uuidString)"
    defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    client = SettingsStorageClient.live(defaults: defaults)
  }

  override func tearDownWithError() throws {
    defaults.removePersistentDomain(forName: suiteName)
    defaults = nil
    client = nil
    suiteName = nil
    try super.tearDownWithError()
  }

  private func makeDate(year: Int, month: Int, day: Int, hour: Int = 0) throws -> Date {
    try XCTUnwrap(
      calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
  }

  private func snap(year: Int, month: Int, day: Int, hour: Int = 0, targetSteps: Int) throws
    -> StepSettingsSnapshot
  {
    StepSettingsSnapshot(
      effectiveDate: try makeDate(year: year, month: month, day: day, hour: hour),
      targetSteps: targetSteps)
  }

  // MUTATION: save/load use different keys or formats (load nil or different
  // array), or save does not write under "settingsHistory" (direct suite read fails).
  func testSaveThenLoadRoundTripsExactly() throws {
    let history = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
    ]

    client.save(history)

    XCTAssertEqual(client.load(), history)
    XCTAssertEqual(
      try JSONDecoder().decode(
        [StepSettingsSnapshot].self,
        from: try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      history)
  }

  // MUTATION: fabricates a default history instead of nil (reducer would never
  // apply `defaultHistory`).
  func testLoadReturnsNilWhenMissing() {
    XCTAssertNil(defaults.data(forKey: "settingsHistory"))
    XCTAssertNil(client.load())
  }

  // MUTATION: force-decodes/crashes, or returns partially decoded data.
  func testLoadReturnsNilWhenStoredDataIsCorrupt() {
    defaults.set(Data("invalid".utf8), forKey: "settingsHistory")

    XCTAssertNil(client.load())
  }

  // MUTATION (B27): returns `[]` — reducer would then normalize-to-empty and
  // wipe settings instead of falling back to defaults (T2's nil case).
  func testLoadReturnsNilWhenStoredHistoryIsEmpty() throws {
    defaults.set(
      try JSONEncoder().encode([StepSettingsSnapshot]()), forKey: "settingsHistory")

    XCTAssertEqual(
      try JSONDecoder().decode(
        [StepSettingsSnapshot].self,
        from: try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      [])
    XCTAssertNil(client.load())
  }

  // MUTATION: append/merge semantics in storage (load returns H1+H2 or H1).
  func testSaveOverwritesPreviousHistory() throws {
    let h1 = [try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000)]
    let h2 = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
    ]

    client.save(h1)
    client.save(h2)

    XCTAssertEqual(client.load(), h2)
    XCTAssertEqual(
      try JSONDecoder().decode(
        [StepSettingsSnapshot].self,
        from: try XCTUnwrap(defaults.data(forKey: "settingsHistory"))),
      h2)
  }

  // MUTATION: key renamed or format changed (e.g. plist/defaults-object) —
  // existing installs silently reset to default history on upgrade. This is
  // the legacy-data compatibility pin.
  func testLoadDecodesExistingOnDiskFormat() throws {
    let history = [
      try snap(year: 2026, month: 5, day: 1, targetSteps: 6_000),
      try snap(year: 2026, month: 5, day: 20, targetSteps: 8_000),
    ]

    // Exactly what the old `StepSettingsStore.persist()` wrote.
    defaults.set(try JSONEncoder().encode(history), forKey: "settingsHistory")

    XCTAssertEqual(client.load(), history)
  }

  // Plan 2 D5/B28: MUTATION: date strategy changed (e.g. ISO-8601 strings) so
  // legacy numeric-second dates no longer decode, or load normalizes/resets
  // times-of-day (09:00 must survive raw). The literal bytes below are what
  // the old `JSONEncoder()` persist wrote: `effectiveDate` as seconds since
  // 2001-01-01 (788950800 = 2026-01-01T09:00Z, 791596800 = 2026-02-01T00:00Z).
  func testLoadDecodesLegacyJSONLiteralWrittenByOldStore() throws {
    let legacyJSON =
      #"[{"effectiveDate":788950800,"targetSteps":7500},{"effectiveDate":791596800,"targetSteps":8000}]"#
    defaults.set(Data(legacyJSON.utf8), forKey: "settingsHistory")

    XCTAssertEqual(
      client.load(),
      [
        try snap(year: 2026, month: 1, day: 1, hour: 9, targetSteps: 7_500),
        try snap(year: 2026, month: 2, day: 1, targetSteps: 8_000),
      ])
  }
}
