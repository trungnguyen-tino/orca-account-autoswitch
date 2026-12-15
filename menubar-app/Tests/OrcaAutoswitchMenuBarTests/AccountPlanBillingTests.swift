import Foundation
import Testing
@testable import OrcaAutoswitchMenuBar

private func day(_ text: String) throws -> Date { try #require(AccountRule.dayFormatter.date(from: text)) }

private func rule(renewsOn: String?, cycle: String? = nil, price: Int? = nil, until: String? = nil) -> AccountRule {
    var rule = AccountRule(email: "a@x", enabled: true, capBusinessHours: 95, capOffHours: 95)
    rule.renewsOn = renewsOn
    rule.cycle = cycle
    rule.price = price
    rule.until = until
    return rule
}

@Test func planLabelsKeepTheMultiplierAndColourByTier() {
    #expect(AccountPlan.label("team") == "TEAM")
    #expect(AccountPlan.label("max_20x") == "MAX 20x")
    #expect(AccountPlan.label("ultra") == "ULTRA")
    #expect(AccountPlan.color("max_5x") == AccountPlan.color("ultra"))
    #expect(AccountPlan.color("pro") != AccountPlan.color("team"))
    #expect(AccountPlan.vnd(1_200_000) == "1.200.000 đ")
}

@Test func monthlyRenewalMovesForwardFromTheAnchorAndKeepsMonthEnds() throws {
    let r = rule(renewsOn: "2026-01-31")
    #expect(r.nextRenewal(now: try day("2026-01-31")) == (try day("2026-01-31")))
    #expect(r.nextRenewal(now: try day("2026-02-10")) == (try day("2026-02-28")))
    #expect(r.nextRenewal(now: try day("2026-03-01")) == (try day("2026-03-31")))
    #expect(r.nextRenewal(now: try day("2025-12-01")) == (try day("2026-01-31")))
}

@Test func yearlyRenewalAndDaysLeftFlagTheLastThreeDays() throws {
    let yearly = rule(renewsOn: "2025-12-20", cycle: "year")
    #expect(yearly.nextRenewal(now: try day("2026-12-14")) == (try day("2026-12-20")))
    #expect(yearly.daysUntilRenewal(now: try day("2026-12-14")) == 6)
    #expect(!yearly.renewalIsDue(now: try day("2026-12-14")))

    let monthly = rule(renewsOn: "2026-11-17")
    let lateEvening = try #require(Calendar.current.date(byAdding: .hour, value: 22, to: try day("2026-12-14")))
    #expect(monthly.daysUntilRenewal(now: lateEvening) == 3)
    #expect(monthly.renewalIsDue(now: lateEvening))
    #expect(!monthly.renewalIsDue(now: try day("2026-12-13")))
    #expect(monthly.daysUntilRenewal(now: try day("2026-12-17")) == 0)
}

@Test func noRenewalWithoutADayOrWhenThePlanEnds() throws {
    #expect(rule(renewsOn: nil).nextRenewal() == nil)
    #expect(rule(renewsOn: "garbage").nextRenewal() == nil)
    let ending = rule(renewsOn: "2026-12-15", until: "2026-12-31")
    #expect(ending.nextRenewal(now: try day("2026-12-14")) == nil)
    #expect(!ending.renewalIsDue(now: try day("2026-12-14")))
}

@Test func monthlyTotalSpreadsYearlyPlansAndSkipsEndedOnes() throws {
    var config = try JSONDecoder().decode(AutoswitchConfig.self, from: Data(#"{"enabled":true,"businessHours":{"days":[1],"start":"08:00","end":"17:00"},"maxStaleMinutes":30,"priority":[]}"#.utf8))
    config.priority = [rule(renewsOn: nil, price: 500_000), rule(renewsOn: nil, price: 900_000, until: "2026-12-01")]
    config.agy = AgyAutoswitchConfig(enabled: false, priority: [rule(renewsOn: nil, cycle: "year", price: 2_400_000)])
    #expect(rule(renewsOn: nil, cycle: "year", price: 2_400_000).monthlyPrice == 200_000)
    #expect(config.monthlyTotal(of: config.allRules, now: try day("2026-12-14")) == 700_000)
    #expect(config.monthlyTotal(of: config.allRules, now: try day("2026-11-30")) == 1_600_000)
}

@Test func decodesThePlanTheScriptWritesForEachAccount() throws {
    let json = #"{"updatedAt":1,"action":"stay","reason":"r","activeAccountId":"a","accounts":[{"id":"a","email":"a@x","plan":"max_20x"},{"id":"b","email":"b@x"}]}"#
    let state = try JSONDecoder().decode(AutoswitchState.self, from: Data(json.utf8))
    #expect(state.accounts?.map(\.plan) == ["max_20x", nil])
}
