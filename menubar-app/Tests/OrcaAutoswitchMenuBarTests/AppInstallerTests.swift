import Foundation
import Testing
@testable import OrcaAutoswitchMenuBar

/// launchd and Orca's Node, faked: which agents are loaded, every call made.
private final class Fakes: @unchecked Sendable {
    var loaded: Set<String> = []
    var bootstraps: [String] = []
    var scriptCalls: [[String]] = []
    var restore: (status: Int32, output: String) = (0, "[restore] System default đã nhận lại login gốc")
}

/// An installer working in a temp folder: bundle with two scripts and the real config.example.json.
private func makeInstaller(_ fakes: Fakes) throws -> (installer: AppInstaller, root: URL) {
    let root = FileManager.default.temporaryDirectory.appending(path: "installer-test-\(UUID().uuidString)")
    let bundle = root.appending(path: "bundle/scripts")
    try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
    try Data("// v1".utf8).write(to: bundle.appending(path: "orca-account-autoswitch.js"))
    try Data("// night".utf8).write(to: bundle.appending(path: "night-watch.js"))
    let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    try FileManager.default.copyItem(at: repo.appending(path: "config.example.json"), to: bundle.appending(path: "config.example.json"))
    let orca = root.appending(path: "Orca")
    FileManager.default.createFile(atPath: orca.path, contents: Data(), attributes: [.posixPermissions: 0o755])

    var installer = AppInstaller()
    installer.bundledScripts = bundle
    installer.dataDirectory = root.appending(path: "Application Support/Orca Autoswitch")
    installer.launchAgentsDirectory = root.appending(path: "LaunchAgents")
    installer.logsDirectory = root.appending(path: "Logs")
    installer.orcaBinary = orca.path
    installer.claudeCLI = orca.path
    installer.launchctl = { arguments in
        switch arguments[0] {
        case "print": return fakes.loaded.contains(arguments[1]) ? 0 : 113
        case "bootout": fakes.loaded.remove(arguments[1]); return 0
        case "bootstrap":
            let label = URL(fileURLWithPath: arguments[2]).deletingPathExtension().lastPathComponent
            fakes.loaded.insert("\(arguments[1])/\(label)")
            fakes.bootstraps.append(label)
            return 0
        default: return 0
        }
    }
    installer.runScript = { script, arguments in
        fakes.scriptCalls.append([script.lastPathComponent] + arguments)
        return fakes.restore
    }
    return (installer, root)
}

private func plist(_ installer: AppInstaller, _ agent: AppInstaller.Agent) throws -> [String: Any] {
    let data = try Data(contentsOf: installer.launchAgentsDirectory.appending(path: "\(agent.label).plist"))
    return try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
}

@Test func firstStartInstallsTheScriptsAConfigWithRotationOffAndBothAgents() throws {
    let fakes = Fakes()
    let (installer, root) = try makeInstaller(fakes)
    defer { try? FileManager.default.removeItem(at: root) }

    #expect(installer.install() == [])
    let data = installer.dataDirectory
    #expect(try String(contentsOf: data.appending(path: "orca-account-autoswitch.js"), encoding: .utf8) == "// v1")
    let config = try JSONDecoder().decode(AutoswitchConfig.self, from: Data(contentsOf: data.appending(path: "config.json")))
    #expect(config.enabled == false)
    #expect(config.priority.isEmpty)
    #expect(config.agy?.enabled == false)
    #expect(config.agy?.priority.isEmpty == true)
    #expect(config.businessHours.days == [1, 2, 3, 4, 5]) // the example's other settings stay

    let autoswitch = try plist(installer, AppInstaller.autoswitchAgent)
    #expect(autoswitch["ProgramArguments"] as? [String] == [installer.orcaBinary, data.appending(path: "orca-account-autoswitch.js").path])
    #expect(autoswitch["StartInterval"] as? Int == 60)
    #expect((autoswitch["EnvironmentVariables"] as? [String: String])?["ELECTRON_RUN_AS_NODE"] == "1")
    #expect(autoswitch["StandardOutPath"] as? String == installer.logsDirectory.appending(path: "orca-account-autoswitch.log").path)
    #expect(try plist(installer, AppInstaller.nightWatchAgent)["StartInterval"] as? Int == 600)
    #expect(Set(fakes.bootstraps) == Set(AppInstaller.agents.map(\.label)))
}

@Test func laterStartsKeepTheConfigAndReloadOnlyWhatChanged() throws {
    let fakes = Fakes()
    let (installer, root) = try makeInstaller(fakes)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = installer.install()
    let configURL = installer.dataDirectory.appending(path: "config.json")
    try Data(#"{"enabled":true}"#.utf8).write(to: configURL)
    try Data("// v2".utf8).write(to: try #require(installer.bundledScripts).appending(path: "orca-account-autoswitch.js"))
    fakes.bootstraps = []

    #expect(installer.install() == [])
    #expect(try String(contentsOf: configURL, encoding: .utf8) == #"{"enabled":true}"#)
    #expect(try String(contentsOf: installer.dataDirectory.appending(path: "orca-account-autoswitch.js"), encoding: .utf8) == "// v2")
    #expect(fakes.bootstraps.isEmpty) // plists unchanged, agents still loaded

    fakes.loaded.remove("gui/\(getuid())/\(AppInstaller.autoswitchAgent.label)") // e.g. booted out by hand
    _ = installer.install()
    #expect(fakes.bootstraps == [AppInstaller.autoswitchAgent.label])
}

@Test func withoutOrcaNothingIsLoadedAndTheReasonIsShown() throws {
    let fakes = Fakes()
    var (installer, root) = try makeInstaller(fakes)
    defer { try? FileManager.default.removeItem(at: root) }
    installer.orcaBinary = root.appending(path: "missing/Orca").path

    #expect(installer.install().first?.contains("Chưa có Orca") == true)
    #expect(fakes.bootstraps.isEmpty)
}

@Test func uninstallGivesTheLoginBackAndRemovesEverything() throws {
    let fakes = Fakes()
    let (installer, root) = try makeInstaller(fakes)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = installer.install()

    #expect(installer.uninstall() == nil)
    #expect(fakes.scriptCalls == [["orca-account-autoswitch.js", "--restore-system-default"]])
    #expect(fakes.loaded.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: installer.dataDirectory.path))
    #expect(try FileManager.default.contentsOfDirectory(atPath: installer.launchAgentsDirectory.path).isEmpty)
}

@Test func uninstallWithNoLoginPutAsideStillRemovesEverything() throws {
    let fakes = Fakes()
    let (installer, root) = try makeInstaller(fakes)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = installer.install()
    fakes.restore = (1, "2026-12-15 10:00:00 [error] không có login System default đã cất")

    #expect(installer.uninstall() == nil)
    #expect(!FileManager.default.fileExists(atPath: installer.dataDirectory.path))
}

@Test func uninstallStopsAndReloadsTheAgentsWhenTheLoginCannotBeGivenBack() throws {
    let fakes = Fakes()
    let (installer, root) = try makeInstaller(fakes)
    defer { try? FileManager.default.removeItem(at: root) }
    _ = installer.install()
    fakes.restore = (1, "2026-12-15 10:00:00 [error] connect ECONNREFUSED /tmp/orca.sock")

    #expect(installer.uninstall()?.contains("ECONNREFUSED") == true)
    #expect(FileManager.default.fileExists(atPath: installer.dataDirectory.appending(path: "config.json").path))
    #expect(fakes.loaded.count == AppInstaller.agents.count)
}
