import Foundation
import Testing
@testable import OrcaAutoswitchMenuBar

/// Shape printed by ~/bin/rtest-machine-status on linuxtest (one free and two busy slots).
private let sampleJSON = #"""
{"generatedAt": 1793376973.36, "threads": 12, "cpuBusy": 57.1, "load": [12.91, 14.99, 16.31],
 "memTotalGB": 61.6, "memAvailableGB": 55.2, "swapUsedGB": 0.9, "uptimeHours": 11.7,
 "slots": [{"number": 1},
           {"number": 2, "since": "2026-10-30 23:15:39", "directory": "/Volumes/DATA/shop-api/.claude/worktrees/fix-login", "command": "go test ./..."},
           {"number": 3, "since": "2026-10-30 23:14:52", "directory": "/private/tmp/claude-501/-Volumes-DATA-DemoWorkspace/2ee988cd/scratchpad/staging-base", "command": "bash -c 'go test ./internal/httpd'"}],
 "queued": 2}
"""#

@Test func decodesTheStatusTheLinuxScriptPrints() throws {
    let status = try JSONDecoder().decode(TestMachineStatus.self, from: Data(sampleJSON.utf8))
    #expect(status.busySlots.map(\.number) == [2, 3])
    #expect(status.freeSlotNumbers == [1])
    #expect(status.summary == "2/3 slot · 2 chờ · CPU 57% · RAM 6,4/61,6 GB")
}

@Test func namesTheProjectOfEachJob() {
    func label(_ directory: String) -> String { TestSlot(number: 1, directory: directory, command: "x").projectLabel }
    #expect(label("/Volumes/DATA/shop-api/.claude/worktrees/fix-login") == "shop-api · fix-login")
    #expect(label("/Users/trungnguyen/Sites/crm-app/.worktrees/backend") == "crm-app · backend")
    #expect(label("/private/tmp/claude-501/-Volumes-DATA-DemoWorkspace/2ee988cd/scratchpad/p14r3") == "DemoWorkspace · scratchpad/p14r3")
    #expect(label("/private/tmp/claude-501/-Users-trungnguyen-Sites-blog/abc/scratchpad") == "blog · scratchpad")
    #expect(label("/Users/trungnguyen/Sites/blog/blog-wt/payments") == "blog-wt/payments")
}

@Test func formatsHowLongAJobHasRun() {
    let start = Date(timeIntervalSince1970: 0)
    #expect(TestMachineFormat.elapsed(since: start, now: start.addingTimeInterval(45)) == "45s")
    #expect(TestMachineFormat.elapsed(since: start, now: start.addingTimeInterval(12 * 60 + 5)) == "12p")
    #expect(TestMachineFormat.elapsed(since: start, now: start.addingTimeInterval(65 * 60)) == "1g05p")
}

@Test func sectionShowsOnlyWhenLinuxtestIsAnSSHHost() {
    #expect(TestMachineMonitor.namesItsOwnHost("host linuxtest\nhostname 192.0.2.10\nuser dev\n"))
    #expect(!TestMachineMonitor.namesItsOwnHost("host linuxtest\nhostname linuxtest\nuser dev\n"))
    #expect(!TestMachineMonitor.namesItsOwnHost(""))
}

@MainActor @Test func goesOfflineWhenSSHFailsAndBackOnlineAfter() async {
    final class Script: @unchecked Sendable { var fail = true }
    let script = Script()
    let monitor = TestMachineMonitor(fetch: {
        if script.fail { throw TestMachineMonitor.SSHError(message: "Không kết nối được linuxtest") }
        return Data(sampleJSON.utf8)
    }, pollEvery: nil)
    await monitor.refresh()
    #expect(monitor.reading == .offline("Không kết nối được linuxtest"))
    script.fail = false
    await monitor.refresh()
    #expect(monitor.status?.queued == 2)
    #expect(monitor.checkedAt != nil)
}
