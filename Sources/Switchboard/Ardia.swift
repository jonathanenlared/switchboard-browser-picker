import AppKit
import SwitchboardCore

enum Ardia {
    static var dataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ArdiaProfiles.supportPath)
    }

    // GUI applications do not inherit the user's interactive shell PATH.
    static var command: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appending(path: ".local/bin/ardia"),
            home.appending(path: "Library/Application Support/Ardia/Programs/cli/current/bin/ardia"),
            URL(fileURLWithPath: "/opt/homebrew/bin/ardia"),
            URL(fileURLWithPath: "/usr/local/bin/ardia"),
        ].first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func profiles() -> [BrowserProfile] {
        guard command != nil,
              let data = try? Data(contentsOf: dataDirectory.appending(path: "session.json")) else { return [] }
        return ArdiaProfiles.profiles(session: data)
    }

    @MainActor
    static func open(_ url: URL, profile: String, appURL: URL, privateWindow: Bool) async {
        guard !privateWindow else {
            showError("Ardia profile links cannot be opened privately through this integration. No link was opened.")
            return
        }
        guard let command else {
            showError("Install Ardia's official Command Line plugin in Ardia Settings › Plugins, then try again. No link was opened.")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        do {
            let application = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
            // A cold launch needs time to publish its control socket. Only retry
            // the read-only readiness probe, never the tab-opening command.
            let readyArguments = ["--data-dir", dataDirectory.path, "call", "profiles.list", "--json"]
            var ready = false
            for _ in 0..<20 {
                if await run(command, arguments: readyArguments, timeout: 1) != nil {
                    ready = true
                    break
                }
                try await Task.sleep(for: .milliseconds(250))
            }
            guard ready else {
                showError("Ardia's Command Line plugin did not become ready. Enable it in Ardia Settings › Plugins, then try again. No link was opened.")
                return
            }
            let arguments = try ArdiaProfiles.openArguments(url: url, profile: profile, dataDirectory: dataDirectory)
            guard let response = await run(command, arguments: arguments, timeout: 15), ArdiaProfiles.didOpen(response) else {
                showError("Ardia could not confirm opening the link in the selected profile. Check Ardia before retrying; the link may already be open.")
                return
            }
            application.activate()
        } catch {
            showError("Ardia could not be started. No link was opened.")
        }
    }

    /// Bound subprocess lifetime; replies stay in memory and are never logged.
    /// No shell expansion and no retry after a possibly successful mutation.
    private static func run(_ executable: URL, arguments: [String], timeout: TimeInterval) async -> Data? {
        await Task.detached {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            var environment = ProcessInfo.processInfo.environment
            for key in ["ARDIA_PORT", "ARDIA_WS", "ARDIA_DATA_DIR"] { environment.removeValue(forKey: key) }
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            // Drain concurrently: `apply` can return more than a pipe buffer.
            let reply = Task.detached { output.fileHandleForReading.readDataToEndOfFile() }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning {
                if Date() >= deadline {
                    process.terminate()
                    return nil
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            let data = await reply.value
            return process.terminationStatus == 0 ? data : nil
        }.value
    }

    @MainActor
    private static func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Couldn't open Ardia profile"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate()
        alert.runModal()
    }
}
