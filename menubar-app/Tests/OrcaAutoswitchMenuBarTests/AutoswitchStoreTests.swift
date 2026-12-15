import Foundation
import Testing
@testable import OrcaAutoswitchMenuBar

/// The orca-account-autoswitch folder (four levels up from this file).
private let projectDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

/// The real config.json, or config.example.json in a fresh clone that has none yet.
private let sourceConfig: URL = {
    let real = projectDirectory.appending(path: "config.json")
    return FileManager.default.fileExists(atPath: real.path) ? real : projectDirectory.appending(path: "config.example.json")
}()

/// Temp folder holding a copy of `sourceConfig`, so tests never touch the live file.
private func makeSandbox() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "autoswitch-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: sourceConfig, to: dir.appending(path: "config.json"))
    return dir
}

/// Runs the real Node decision module against a config file, with `rule`'s account active,
/// and returns the decision's reason.
private func scriptReason(configAt url: URL, active rule: AccountRule) throws -> String {
    let js = """
    const fs = require('fs');
    const { decideSwitch } = require(process.argv[1]);
    const config = JSON.parse(fs.readFileSync(process.argv[2], 'utf8'));
    const r = decideSwitch({ accounts: [{ id: 'a', email: process.argv[3], organizationUuid: process.argv[4] || undefined }],
      activeAccountId: 'a', usageById: new Map(), config, now: Date.now() });
    process.stdout.write(r.reason);
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["node", "-e", js, projectDirectory.appending(path: "pick-next-account.js").path, url.path,
                         rule.email, rule.organizationUuid ?? ""]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()
    return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
}

@Test func decodesTheLiveConfigAndRoundTrips() throws {
    let data = try Data(contentsOf: sourceConfig)
    let config = try JSONDecoder().decode(AutoswitchConfig.self, from: data)
    #expect(!config.priority.isEmpty)
    let again = try JSONDecoder().decode(AutoswitchConfig.self, from: JSONEncoder().encode(config))
    #expect(again == config)
}

@Test func decodesStateWithStaleNullUsage() throws {
    let json = #"{"updatedAt":1791654040658,"action":"stay","reason":"r","activeAccountId":"a","accounts":[{"id":"a","email":"a@x","organizationUuid":"o1","organizationName":"Org 1"},{"id":"b","email":"a@x","organizationUuid":"o2","organizationName":"Org 2"}],"businessHours":false,"usage":{"a":41,"b":null},"stale":["a"],"windows":{"a":{"session":{"used":41,"resetsAt":1791726600000},"weekly":null,"fableWeekly":{"used":4,"resetsAt":null}},"b":null}}"#
    let state = try JSONDecoder().decode(AutoswitchState.self, from: Data(json.utf8))
    #expect(state.activeAccount?.organizationName == "Org 1")
    #expect(state.displayName(of: try #require(state.activeAccount)) == "a@x · Org 1")
    #expect(state.account(for: AccountRule(email: "a@x", organizationUuid: "o2", enabled: true, capBusinessHours: 1, capOffHours: 1))?.id == "b")
    #expect(state.usage?["a"] == .some(41))
    #expect(state.usage?["b"] == .some(nil))
    #expect(state.stale == ["a"])
    #expect(state.windows?["a"]??.session == UsageWindow(used: 41, resetsAt: 1791726600000))
    #expect(state.windows?["a"]??.weekly == nil)
    #expect(state.windows?["a"]??.fableWeekly?.resetsAt == nil)
    #expect(state.windows?["b"] == .some(nil))
    #expect(state.primes == nil)
    let primed = try JSONDecoder().decode(AutoswitchState.self, from: Data(#"{"updatedAt":1,"action":"stay","reason":"r","primes":{"a":{"primedAt":1791968460000,"resetsAt":1791986400000},"b":{"failedAt":1,"error":"exit 1","retryAt":2}}}"#.utf8))
    #expect(primed.primes?["a"] == PrimeRecord(primedAt: 1791968460000, resetsAt: 1791986400000))
    #expect(primed.primes?["b"]?.error == "exit 1")
    let errorRun = try JSONDecoder().decode(AutoswitchState.self, from: Data(#"{"updatedAt":1,"action":"error","reason":"x"}"#.utf8))
    #expect(errorRun.usage == nil)
    #expect(errorRun.backgroundStuck == nil)
}

/// stuck-background-sessions.js output as the script writes it (22/11: a /bg session stuck on work1).
@Test func decodesStuckBackgroundSessionsWithTheirResumeCommand() throws {
    let json = #"{"updatedAt":1,"action":"stay","reason":"r","backgroundStuck":[{"sessionId":"1b8ef5f5-8180-4cf9-a448-998af3721c38","name":"Thiết kế trang chủ Phase 7","cwd":"/Volumes/DATA/DemoWorkspace","notice":"You've hit your 5-hour limit · resets 12:10am (Asia/Saigon)","accountIds":["work1"]}]}"#
    let stuck = try #require(try JSONDecoder().decode(AutoswitchState.self, from: Data(json.utf8)).backgroundStuck?.first)
    #expect(stuck.name == "Thiết kế trang chủ Phase 7")
    #expect(stuck.accountIds == ["work1"])
    #expect(stuck.resumeCommand == "cd '/Volumes/DATA/DemoWorkspace' && claude -r 1b8ef5f5-8180-4cf9-a448-998af3721c38")
}

@MainActor @Test func editsAreWrittenToDiskAndHonouredByTheScript() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    let first = try #require(store.config?.priority.first)
    store.update { $0.enabled = true }
    store.ruleBinding(first.id, \.enabled, fallback: false).wrappedValue = true

    #expect(try scriptReason(configAt: dir.appending(path: "config.json"), active: first).contains("không đọc được usage"))

    let second = try #require(store.config?.priority.dropFirst().first)
    store.update { $0.enabled = false; $0.primeResets = true; $0.nightWatch = true }
    store.ruleBinding(first.id, \.capBusinessHours, fallback: 0).wrappedValue = 55
    store.move(first.id, to: second.id)

    let onDisk = try JSONDecoder().decode(AutoswitchConfig.self, from: Data(contentsOf: dir.appending(path: "config.json")))
    #expect(onDisk == store.config)
    #expect(onDisk.enabled == false && onDisk.primeResets == true && onDisk.nightWatch == true)
    #expect(onDisk.priority[1].email == first.email)
    #expect(onDisk.priority[1].capBusinessHours == 55)
    #expect(try scriptReason(configAt: dir.appending(path: "config.json"), active: first).contains("TẮT"))
}

@MainActor @Test func dragOntoItselfOrAnUnknownRowIsANoOp() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    let before = store.config
    let first = try #require(before?.priority.first?.id)
    store.move(first, to: first)
    store.move(first, to: "no-such-rule")
    #expect(store.config == before)
}

@MainActor @Test func dragUpPutsTheRowWhereTheTargetWas() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    let ids = try #require(store.config?.priority.map(\.id))
    try #require(ids.count >= 3)
    store.move(ids[2], to: ids[0])
    #expect(store.config?.priority.map(\.id).prefix(3) == [ids[2], ids[0], ids[1]])
}

@MainActor @Test func switchAndRefreshRequestsAreWrittenForTheScript() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    store.requestSwitch(to: "acc-1")
    let request = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "switch-request.json"))) as? [String: Any]
    #expect(request?["accountId"] as? String == "acc-1")
    #expect((request?["requestedAt"] as? Double ?? 0) > 0)
    #expect(store.pendingSwitchID == "acc-1")

    store.requestRefresh()
    let refresh = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "refresh-request.json"))) as? [String: Any]
    #expect((refresh?["requestedAt"] as? Double ?? 0) > 0)
    #expect(store.isRefreshing)
    try FileManager.default.removeItem(at: dir.appending(path: "refresh-request.json")) // the script took it
    store.reload()
    #expect(!store.isRefreshing)
}

@MainActor @Test func syncWithOrcaAddsNewAccountsAndDropsRemovedOnes() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    store.update {
        $0.priority = [
            AccountRule(email: "bn@x", organizationUuid: "org-own", enabled: true, capBusinessHours: 80, capOffHours: 90),
            AccountRule(email: "gone@x", enabled: true, capBusinessHours: 95, capOffHours: 95)
        ]
    }
    // Same email in a second organization + a brand-new account; gone@x was removed in Orca.
    let state = #"{"updatedAt":1,"action":"stay","reason":"r","accounts":[{"id":"1","email":"bn@x","organizationUuid":"org-own","organizationName":"Personal"},{"id":"2","email":"bn@x","organizationUuid":"org-team","organizationName":"Team"},{"id":"3","email":"new@x","organizationUuid":"org-n","organizationName":"N"}]}"#
    try Data(state.utf8).write(to: dir.appending(path: "state.json"))
    store.reload()

    #expect(store.accountsMissingFromPriority.map(\.id) == ["2", "3"])
    #expect(store.rulesMissingFromOrca.map(\.email) == ["gone@x"])
    store.syncWithOrca()

    let onDisk = try JSONDecoder().decode(AutoswitchConfig.self, from: Data(contentsOf: dir.appending(path: "config.json")))
    #expect(onDisk.priority == [
        AccountRule(email: "bn@x", organizationUuid: "org-own", enabled: true, capBusinessHours: 80, capOffHours: 90),
        AccountRule(email: "bn@x", organizationUuid: "org-team", enabled: true, capBusinessHours: 95, capOffHours: 95),
        AccountRule(email: "new@x", organizationUuid: "org-n", enabled: true, capBusinessHours: 95, capOffHours: 95)
    ])
    #expect(store.accountsMissingFromPriority.isEmpty && store.rulesMissingFromOrca.isEmpty)
}

@MainActor @Test func aFailedRunNeverLooksLikeEveryAccountWasRemoved() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data(#"{"updatedAt":1,"action":"error","reason":"Orca tắt"}"#.utf8).write(to: dir.appending(path: "state.json"))
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    let before = store.config
    #expect(store.rulesMissingFromOrca.isEmpty)
    store.syncWithOrca()
    #expect(store.config == before)
}

@Test func untilDateKeepsTheWholeDayAndRoundTrips() throws {
    var rule = AccountRule(email: "a@x", enabled: true, capBusinessHours: 95, capOffHours: 95)
    #expect(!rule.isExpired())
    rule.until = "2026-10-12"
    let lastDay = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 12, hour: 23, minute: 59)))
    let nextDay = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 10, day: 13)))
    #expect(!rule.isExpired(now: lastDay))
    #expect(rule.isExpired(now: nextDay))
    let again = try JSONDecoder().decode(AccountRule.self, from: JSONEncoder().encode(rule))
    #expect(again.until == "2026-10-12")
}

@Test func decodesTheHistorySummaryTheScriptWrites() throws {
    let json = #"{"generatedAt":1,"days":[{"date":"2026-10-24","switches":31,"accounts":{"A":{"used":381,"liveMinutes":648,"switchesTo":5}}},{"date":"2026-10-23","switches":0,"accounts":{}}]}"#
    let history = try JSONDecoder().decode(HistorySummary.self, from: Data(json.utf8))
    #expect(history.days.first?.accounts["A"] == HistoryEntry(used: 381, liveMinutes: 648, switchesTo: 5))
    #expect(history.days.last?.accounts.isEmpty == true)
}

@Test func decodesAgyStateWithGeminiAndOtherBuckets() throws {
    let json = #"""
    {
      "updatedAt": 1796988867769,
      "action": "stay",
      "reason": "claude ok",
      "agy": {
        "action": "stay",
        "reason": "alice@example.com 24% < trần 95%",
        "activeAccountId": "a1",
        "accounts": [
          {"id": "a1", "email": "alice@example.com"},
          {"id": "a2", "email": "bob@example.com", "displayName": "Bob"}
        ],
        "usage": {"a1": 24, "a2": 100},
        "stale": ["a2"],
        "windows": {
          "a1": {
            "geminiSession": {"used": 18, "resetsAt": 1796990000000},
            "geminiWeekly": {"used": 24, "resetsAt": 1797557626000},
            "otherSession": {"used": 0, "resetsAt": null},
            "otherWeekly": {"used": 10, "resetsAt": 1797552431000}
          },
          "a2": null
        }
      }
    }
    """#
    let state = try JSONDecoder().decode(AutoswitchState.self, from: Data(json.utf8))
    let agy = try #require(state.agy)
    #expect(agy.activeAccount?.email == "alice@example.com")
    #expect(agy.displayName(of: try #require(agy.accounts?.last)) == "bob@example.com · Bob")
    #expect(agy.usage?["a1"] == .some(24))
    #expect(agy.windows?["a1"]??.geminiWeekly == UsageWindow(used: 24, resetsAt: 1797557626000))
    #expect(agy.windows?["a1"]??.otherWeekly == UsageWindow(used: 10, resetsAt: 1797552431000))
    #expect(agy.windows?["a2"] == .some(nil))
}

@MainActor @Test func agySyncReorderAndManualSwitchWriteToDisk() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    store.update {
        $0.agy = AgyAutoswitchConfig(enabled: true, priority: [
            AccountRule(email: "keep@gmail.com", enabled: true, capBusinessHours: 80, capOffHours: 90),
            AccountRule(email: "gone@gmail.com", enabled: true, capBusinessHours: 95, capOffHours: 95)
        ])
    }
    let state = #"""
    {
      "updatedAt": 1,
      "action": "stay",
      "reason": "r",
      "agy": {
        "action": "stay",
        "reason": "r",
        "activeAccountId": "k",
        "accounts": [
          {"id": "k", "email": "keep@gmail.com"},
          {"id": "n", "email": "new@gmail.com"}
        ]
      }
    }
    """#
    try Data(state.utf8).write(to: dir.appending(path: "state.json"))
    store.reload()

    #expect(store.agyAccountsMissingFromPriority.map(\.email) == ["new@gmail.com"])
    #expect(store.agyRulesMissingFromOrca.map(\.email) == ["gone@gmail.com"])
    store.syncAgyWithOrca()

    #expect(store.config?.agy?.priority.map(\.email) == ["keep@gmail.com", "new@gmail.com"])
    store.moveAgy("new@gmail.com", to: "keep@gmail.com")
    #expect(store.config?.agy?.priority.map(\.email) == ["new@gmail.com", "keep@gmail.com"])

    store.agyRuleBinding("new@gmail.com", \.capBusinessHours, fallback: 0).wrappedValue = 75
    store.agyEnabledBinding.wrappedValue = false
    let onDisk = try JSONDecoder().decode(AutoswitchConfig.self, from: Data(contentsOf: dir.appending(path: "config.json")))
    #expect(onDisk.agy?.enabled == false)
    #expect(onDisk.agy?.priority.first?.capBusinessHours == 75)

    store.requestAgySwitch(to: "n")
    let request = try JSONSerialization.jsonObject(with: Data(contentsOf: dir.appending(path: "agy-switch-request.json"))) as? [String: Any]
    #expect(request?["accountId"] as? String == "n")
    #expect(store.pendingAgySwitchID == "n")
}

@MainActor @Test func billingFieldsAreSavedForBothProvidersAndTheScriptStillDecides() throws {
    let dir = try makeSandbox()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = AutoswitchStore(directory: dir, pollEvery: nil)
    let first = try #require(store.config?.priority.first)
    store.update { $0.enabled = true; $0.agy = AgyAutoswitchConfig(enabled: false, priority: [AccountRule(email: "g@x", enabled: true, capBusinessHours: 95, capOffHours: 95)]) }
    store.ruleBinding(first.id, \.enabled, fallback: false).wrappedValue = true
    store.ruleBinding(first.id, \.price, fallback: nil).wrappedValue = 1_200_000
    store.ruleBinding(first.id, \.renewsOn, fallback: nil).wrappedValue = "2026-12-17"
    store.agyRuleBinding("g@x", \.plan, fallback: nil).wrappedValue = "ultra"
    store.agyRuleBinding("g@x", \.cycle, fallback: nil).wrappedValue = "year"

    let onDisk = try JSONDecoder().decode(AutoswitchConfig.self, from: Data(contentsOf: dir.appending(path: "config.json")))
    #expect(onDisk == store.config)
    #expect(onDisk.priority[0].price == 1_200_000 && onDisk.priority[0].renewsOn == "2026-12-17")
    #expect(onDisk.agy?.priority[0].plan == "ultra" && onDisk.agy?.priority[0].cycle == "year")
    #expect(try scriptReason(configAt: dir.appending(path: "config.json"), active: first).contains("không đọc được usage"))
}
