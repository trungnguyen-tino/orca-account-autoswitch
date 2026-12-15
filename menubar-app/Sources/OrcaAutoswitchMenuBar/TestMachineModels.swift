import Foundation

/// Mirror of the JSON `~/bin/rtest-machine-status` prints on the Linux test machine (`linuxtest`):
/// CPU over one second, load, RAM, and the rtest slots (`rtest-run --status`).
struct TestMachineStatus: Codable, Equatable {
    var generatedAt: Double
    var threads: Int
    /// % of all threads busy, measured over one second.
    var cpuBusy: Double
    /// 1, 5 and 15 minute load averages.
    var load: [Double]
    var memTotalGB: Double
    var memAvailableGB: Double
    var swapUsedGB: Double
    var uptimeHours: Double
    var slots: [TestSlot]
    /// rtest jobs waiting because every slot is busy.
    var queued: Int

    var busySlots: [TestSlot] { slots.filter(\.isBusy) }
    var freeSlotNumbers: [Int] { slots.filter { !$0.isBusy }.map(\.number) }
    var memUsedGB: Double { memTotalGB - memAvailableGB }

    /// One line for the collapsed section: "5/10 slot · 2 chờ · CPU 57% · RAM 6,4/61,6 GB".
    var summary: String {
        var parts = ["\(busySlots.count)/\(slots.count) slot"]
        if queued > 0 { parts.append("\(queued) chờ") }
        parts.append("CPU \(Int(cpuBusy.rounded()))%")
        parts.append("RAM \(TestMachineFormat.gb(memUsedGB))/\(TestMachineFormat.gb(memTotalGB)) GB")
        return parts.joined(separator: " · ")
    }

    /// How worried the section header should look.
    var alert: TestMachineAlert { TestMachineAlert.level(for: self) }
}

/// One rtest slot; `command` is nil when the slot is free.
struct TestSlot: Codable, Equatable {
    var number: Int
    /// "yyyy-MM-dd HH:mm:ss", the Linux machine's local time (same zone as the Mac).
    var since: String?
    /// The job's folder as a Mac path.
    var directory: String?
    var command: String?

    var isBusy: Bool { command != nil }

    private static let sinceFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    var startedAt: Date? { since.flatMap(Self.sinceFormatter.date(from:)) }

    /// Short name of the job's project: "shop-api · fix-login" for a worktree,
    /// "DemoWorkspace · scratchpad/p14r3" for a Claude scratchpad, else the last two folders.
    var projectLabel: String {
        guard let directory else { return "—" }
        let parts = directory.split(separator: "/").map(String.init)
        for marker in [".claude", ".worktrees"] {
            if let index = parts.firstIndex(of: marker), index > 0 {
                let tail = parts.dropFirst(index + 1).filter { $0 != "worktrees" }
                return ([parts[index - 1]] + tail).joined(separator: " · ")
            }
        }
        if let index = parts.firstIndex(of: "scratchpad"), index >= 2, parts.first == "private" {
            // /private/tmp/claude-501/<escaped project dir>/<session id>/scratchpad/<rest>
            var project = parts[index - 2]
            for prefix in ["-Volumes-DATA-", "-Users-trungnguyen-Sites-", "-Users-trungnguyen-"] where project.hasPrefix(prefix) {
                project.removeFirst(prefix.count)
                break
            }
            return project + " · " + (["scratchpad"] + parts.dropFirst(index + 1)).joined(separator: "/")
        }
        return parts.suffix(2).joined(separator: "/")
    }
}

/// Header colour of the test-machine section.
enum TestMachineAlert: Equatable {
    /// Room for more jobs.
    case normal
    /// Getting full: worth knowing before starting a long suite.
    case busy
    /// Jobs are waiting or the machine is out of headroom.
    case overloaded

    static func level(for status: TestMachineStatus) -> TestMachineAlert {
        // TODO(Sếp): chọn ngưỡng đổi màu cho tiêu đề "Máy test Linux" (5–10 dòng).
        // Dữ liệu có: status.queued (job đang chờ), status.busySlots.count / status.slots.count,
        // status.cpuBusy (% đo trong 1 giây — dao động mạnh), status.load[1] (tải 5 phút, so với
        // status.threads = 12), status.memAvailableGB.
        return .normal
    }
}

enum TestMachineFormat {
    /// "6,4" — one decimal, Vietnamese comma.
    static func gb(_ value: Double) -> String {
        String(format: "%.1f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// Time a job has been running: "45s", "12p", "1g05p".
    static func elapsed(since start: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(start)))
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)p" }
        return "\(minutes / 60)g\(String(format: "%02d", minutes % 60))p"
    }
}
