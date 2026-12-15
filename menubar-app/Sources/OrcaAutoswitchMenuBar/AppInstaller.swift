import Foundation

/// Installs the app like any Mac app. The Node scripts ship inside the bundle (Contents/Resources/scripts)
/// and run from `dataDirectory`, where they keep config.json and their state files next to themselves
/// (`__dirname`); two launch agents run them with Orca's bundled Node. `install()` runs at every start
/// and only touches what changed: scripts are recopied, plists rewritten and their agents reloaded.
struct AppInstaller {
    static let dataDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appending(path: "Library/Application Support/Orca Autoswitch")
    /// Orca's Electron binary doubles as Node (ELECTRON_RUN_AS_NODE=1), so nothing else is needed.
    static let orcaBinary = "/Applications/Orca.app/Contents/MacOS/Orca"

    struct Agent {
        let label: String
        let script: String
        /// Seconds between runs.
        let interval: Int
        /// ~/Library/Logs/<log>.log and .err (orca-account-autoswitch.js reads its own .log back).
        let log: String
    }

    static let autoswitchAgent = Agent(label: "com.trung.orca-account-autoswitch", script: "orca-account-autoswitch.js", interval: 60, log: "orca-account-autoswitch")
    static let nightWatchAgent = Agent(label: "com.trung.orca-night-watch", script: "night-watch.js", interval: 600, log: "orca-night-watch")
    static let agents = [autoswitchAgent, nightWatchAgent]

    var bundledScripts = Bundle.main.resourceURL?.appending(path: "scripts")
    var dataDirectory = AppInstaller.dataDirectory
    var launchAgentsDirectory = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/LaunchAgents")
    var logsDirectory = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Logs")
    var orcaBinary = AppInstaller.orcaBinary
    var claudeCLI = NSHomeDirectory() + "/.local/bin/claude"
    /// `launchctl <arguments>` → exit status.
    var launchctl: (_ arguments: [String]) -> Int32 = AppInstaller.runLaunchctl
    /// Runs a script with Orca's Node → exit status and its output.
    var runScript: (_ script: URL, _ arguments: [String]) -> (status: Int32, output: String) = AppInstaller.runWithOrcaNode

    private var domain: String { "gui/\(getuid())" }

    /// Brings the install up to date. Returns what still blocks it, ready to show (empty = all good).
    func install() -> [String] {
        guard let bundledScripts, FileManager.default.fileExists(atPath: bundledScripts.path) else {
            return ["Bản build này không kèm script (Contents/Resources/scripts): build bằng build-menubar-app.sh"]
        }
        var problems: [String] = []
        if !FileManager.default.isExecutableFile(atPath: claudeCLI) {
            problems.append("Chưa có Claude Code ở ~/.local/bin/claude: mồi reset 5h và giữ đăng nhập sẽ không chạy")
        }
        do {
            try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
            try copyChangedScripts(from: bundledScripts)
            try createConfigIfMissing()
            guard FileManager.default.isExecutableFile(atPath: orcaBinary) else {
                return ["Chưa có Orca ở /Applications/Orca.app: cài Orca rồi mở lại app"] + problems
            }
            try FileManager.default.createDirectory(at: launchAgentsDirectory, withIntermediateDirectories: true)
            for agent in Self.agents {
                if let problem = try load(agent) { problems.append(problem) }
            }
        } catch {
            problems.append("Cài đặt lỗi: \(error.localizedDescription)")
        }
        return problems
    }

    /// Stops both agents, gives System default (~/.claude) its own login back, then removes the agents
    /// and the data folder. nil when done; otherwise why it stopped, with the agents loaded again.
    func uninstall() -> String? {
        for agent in Self.agents { _ = launchctl(["bootout", "\(domain)/\(agent.label)"]) }
        let restore = runScript(dataDirectory.appending(path: Self.autoswitchAgent.script), ["--restore-system-default"])
        // "No login put aside" = the shared login never took over this Mac's: nothing to give back.
        if restore.status != 0 && !restore.output.contains("không có login System default đã cất") {
            _ = install()
            let reason = restore.output.split(separator: "\n").last.map(String.init) ?? "mã \(restore.status)"
            return "Chưa gỡ: không trả được login gốc cho System default (\(reason)). Mở Orca rồi thử lại."
        }
        for agent in Self.agents {
            try? FileManager.default.removeItem(at: launchAgentsDirectory.appending(path: "\(agent.label).plist"))
        }
        try? FileManager.default.removeItem(at: dataDirectory)
        return nil
    }

    /// The agent's launchd plist: Orca's Node runs the script from the data folder every `interval`.
    func plistData(_ agent: Agent) throws -> Data {
        let plist: [String: Any] = [
            "Label": agent.label,
            "ProgramArguments": [orcaBinary, dataDirectory.appending(path: agent.script).path],
            "EnvironmentVariables": ["ELECTRON_RUN_AS_NODE": "1"],
            "StartInterval": agent.interval,
            "RunAtLoad": true,
            "StandardOutPath": logsDirectory.appending(path: "\(agent.log).log").path,
            "StandardErrorPath": logsDirectory.appending(path: "\(agent.log).err").path,
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private func copyChangedScripts(from source: URL) throws {
        for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
            let target = dataDirectory.appending(path: file.lastPathComponent)
            let data = try Data(contentsOf: file)
            if (try? Data(contentsOf: target)) != data { try data.write(to: target, options: .atomic) }
        }
    }

    /// First start: the example config with rotation off and no accounts. "Cập nhật danh sách" then
    /// fills the lists from Orca; every other setting keeps the example's value.
    private func createConfigIfMissing() throws {
        let target = dataDirectory.appending(path: "config.json")
        guard !FileManager.default.fileExists(atPath: target.path) else { return }
        let example = try Data(contentsOf: dataDirectory.appending(path: "config.example.json"))
        var config = try JSONSerialization.jsonObject(with: example) as? [String: Any] ?? [:]
        config["enabled"] = false
        config["priority"] = [Any]()
        config["agy"] = ["enabled": false, "priority": [Any]()] as [String: Any]
        try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
            .write(to: target, options: .atomic)
    }

    /// Writes the agent's plist and (re)loads it when the plist changed or launchd no longer has it.
    private func load(_ agent: Agent) throws -> String? {
        let plist = launchAgentsDirectory.appending(path: "\(agent.label).plist")
        let data = try plistData(agent)
        let changed = (try? Data(contentsOf: plist)) != data
        let target = "\(domain)/\(agent.label)"
        if !changed && launchctl(["print", target]) == 0 { return nil }
        if changed { try data.write(to: plist, options: .atomic) }
        _ = launchctl(["bootout", target])
        // launchd finishes a bootout in the background: a bootstrap right after can fail once or twice.
        for attempt in 1...5 {
            if launchctl(["bootstrap", domain, plist.path]) == 0 { return nil }
            Thread.sleep(forTimeInterval: 0.3 * Double(attempt))
        }
        return "Không nạp được launch agent \(agent.label): thử mở lại app"
    }

    static func runLaunchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    static func runWithOrcaNode(_ script: URL, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: orcaBinary)
        process.arguments = [script.path] + arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["ELECTRON_RUN_AS_NODE": "1"]) { $1 }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, output)
    }
}
