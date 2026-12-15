import Foundation
import Testing
@testable import OrcaAutoswitchMenuBar

/// Epoch ms of a local date and time.
private func epochMs(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) throws -> Double {
    let date = try #require(Calendar.current.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)))
    return date.timeIntervalSince1970 * 1000
}

@Test func weeklyResetAlwaysNamesTheDayAndRoundsToTheMinute() throws {
    // Anthropic reports some weekly resets as hh:59:59; 9 Nov 2026 is a Monday, 8 Nov a Sunday.
    #expect(ResetFormat.dayLabel(try epochMs(2026, 11, 9, 19, 59, 59)) == "T2 20:00")
    #expect(ResetFormat.dayLabel(try epochMs(2026, 11, 8, 3, 0)) == "CN 03:00")
    #expect(ResetFormat.dayLabel(try epochMs(2026, 11, 10, 11, 59, 20)) == "T3 11:59")
    #expect(ResetFormat.fullLabel(try epochMs(2026, 11, 11, 19, 59, 59)) == "T4 11/11 20:00")
}
