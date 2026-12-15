import Foundation
import Observation

/// Polls the Linux test machine over SSH (`ssh linuxtest ~/bin/rtest-machine-status`) every 15 seconds.
/// Kept apart from AutoswitchStore: the account switcher must never wait on another machine.
@MainActor @Observable
final class TestMachineMonitor {
    enum Reading: Equatable {
        case loading
        case online(TestMachineStatus)
        /// Why the last check failed, ready to show.
        case offline(String)
    }

    typealias Fetch = @Sendable () async throws -> Data

    private(set) var reading: Reading = .loading
    private(set) var checkedAt: Date?
    private(set) var isChecking = false
    private let fetch: Fetch

    init(fetch: @escaping Fetch = TestMachineMonitor.sshFetch, pollEvery interval: Duration? = .seconds(15)) {
        self.fetch = fetch
        guard let interval else { return }
        Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: interval)
            }
        }
    }

    var status: TestMachineStatus? {
        if case .online(let status) = reading { return status }
        return nil
    }

    func refresh() async {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false; checkedAt = Date() }
        do {
            reading = .online(try JSONDecoder().decode(TestMachineStatus.self, from: try await fetch()))
        } catch let error as SSHError {
            reading = .offline(error.message)
        } catch {
            reading = .offline("Không đọc được trạng thái: \(error.localizedDescription)")
        }
    }

    struct SSHError: Error {
        let message: String
    }

    /// True when `linuxtest` is a Host in the SSH config (Includes too). `ssh -G` prints the resolved
    /// settings without connecting; with no such Host the hostname stays the bare alias.
    nonisolated static func isSSHHostConfigured() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = ["-G", "linuxtest"]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        let output = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return process.terminationStatus == 0 && namesItsOwnHost(output)
    }

    /// `ssh -G linuxtest` output → whether the config gave the alias a HostName of its own.
    nonisolated static func namesItsOwnHost(_ resolvedConfig: String) -> Bool {
        resolvedConfig.split(separator: "\n").contains { $0.hasPrefix("hostname ") && $0 != "hostname linuxtest" }
    }

    /// Runs the status script on `linuxtest` (Host in ~/.ssh/config). Off the main thread; a dead
    /// machine fails within a few seconds (ConnectTimeout + ServerAlive).
    nonisolated static func sshFetch() async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
                process.arguments = [
                    "-o", "BatchMode=yes", "-o", "ConnectTimeout=3",
                    "-o", "ServerAliveInterval=3", "-o", "ServerAliveCountMax=2",
                    "linuxtest", "~/bin/rtest-machine-status",
                ]
                let stdout = Pipe(), stderr = Pipe()
                process.standardOutput = stdout
                process.standardError = stderr
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: SSHError(message: "Không chạy được ssh: \(error.localizedDescription)"))
                    return
                }
                let output = stdout.fileHandleForReading.readDataToEndOfFile()
                let errors = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                switch process.terminationStatus {
                case 0:
                    continuation.resume(returning: output)
                case 255:
                    continuation.resume(throwing: SSHError(message: "Không kết nối được linuxtest — máy tắt hoặc mất mạng"))
                default:
                    let detail = errors.split(separator: "\n").last.map(String.init) ?? "mã \(process.terminationStatus)"
                    continuation.resume(throwing: SSHError(message: "rtest-machine-status lỗi: \(detail)"))
                }
            }
        }
    }
}
