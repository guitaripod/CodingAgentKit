import Foundation

/// The Claude Code processes of this machine, as far as it can say.
public enum LiveCLI {
    /// The sessions a live Claude Code process is serving, read off the machine: a CLI that has
    /// launched background work keeps a handle on that session's `<tmp>/claude-<uid>/<project>/
    /// <session>/tasks` directory for the rest of its life, so the session ids behind those
    /// handles are exactly the conversations whose background agents and runs can still be alive.
    ///
    /// The handle is the CLI's own implementation, not a promise, so the answer is only given when
    /// the machine demonstrably speaks it: empty when no CLI is running at all, the set when at
    /// least one CLI is seen holding a tasks directory, and nil — cannot say — when the process
    /// table cannot be read, a CLI's handles cannot be, or CLIs are running and none holds one. A
    /// Mac has no table to read and cannot say.
    public static func sessionsServed() -> Set<String>? {
        #if canImport(Darwin)
            return nil
        #else
            guard let entries = try? FileManager.default.contentsOfDirectory(atPath: "/proc") else {
                return nil
            }
            var served = Set<String>()
            var sawCLI = false
            for entry in entries {
                guard let pid = Int32(entry), isClaudeCLI(pid) else { continue }
                sawCLI = true
                guard
                    let fds = try? FileManager.default.contentsOfDirectory(
                        atPath: "/proc/\(pid)/fd")
                else { return nil }
                for fd in fds {
                    guard
                        let target = try? FileManager.default.destinationOfSymbolicLink(
                            atPath: "/proc/\(pid)/fd/\(fd)"),
                        let session = taskSession(in: target)
                    else { continue }
                    served.insert(session)
                }
            }
            guard sawCLI else { return [] }
            return served.isEmpty ? nil : served
        #endif
    }

    /// The session a path under a CLI's task directory belongs to: the component before `tasks`,
    /// under a `claude-<uid>` root.
    static func taskSession(in path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let tasks = parts.lastIndex(of: "tasks"), tasks >= 2,
            parts[..<tasks].contains(where: { $0.hasPrefix("claude-") })
        else { return nil }
        return String(parts[tasks - 1])
    }

    /// A Claude Code process, however it was installed: the native binary names itself `claude`,
    /// a package install runs under node with the package on its command line. The bridge itself
    /// is `tailscode-server` and never matches. The command line is read only for a JavaScript
    /// runtime: this runs over every process on the machine every two seconds, and reading the
    /// command line of each one doubled the files it opened for nothing.
    private static func isClaudeCLI(_ pid: Int32) -> Bool {
        guard let comm = ProcFile.text(at: "/proc/\(pid)/comm")?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        else { return false }
        if comm == "claude" { return true }
        guard scriptRuntimes.contains(comm) || isVersionName(comm),
            let data = ProcFile.data(at: "/proc/\(pid)/cmdline"),
            !data.isEmpty
        else { return false }
        let arguments = data.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
        if let first = arguments.first, (first as NSString).lastPathComponent == "claude" {
            return true
        }
        return arguments.prefix(3).contains { $0.contains("@anthropic-ai/claude-code") }
    }

    private static let scriptRuntimes: Set<String> = ["node", "nodejs", "bun"]

    /// A native install runs a binary named for its version (`versions/2.1.323`), which is the
    /// name the kernel shows until the CLI renames itself `claude` a moment into its life.
    private static func isVersionName(_ comm: String) -> Bool {
        !comm.isEmpty && comm.allSatisfy { $0.isNumber || $0 == "." }
    }
}

/// A `/proc` file read whole.
///
/// Read through a handle rather than `FileManager.contents(atPath:)`, `Data(contentsOf:)`
/// or `String(contentsOfFile:)`: Foundation's whole-file readers leak the 4 KB buffer they
/// allocate for a file whose size reads as zero whenever the read comes back empty, and
/// procfs reports every file's size as zero while a kernel thread's `cmdline` and most
/// `children` lists really are empty. The owners probe walks every process on the machine
/// every two seconds and the stall probe every thread of every live CLI, so the bridge
/// leaked about a megabyte a second on a busy machine until the kernel killed it.
public enum ProcFile {
    /// Empty when the file is empty, nil when it cannot be opened or read.
    public static func data(at path: String) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        do {
            return try handle.readToEnd() ?? Data()
        } catch {
            return nil
        }
    }

    /// `String(contentsOfFile:)` is not an option for more than the leak: on Swift 6.4 it throws
    /// "not in the correct format" for `/proc/stat`, which is longer than the 4 KB it reads first,
    /// and traps on an overlapping copy when several reads race.
    public static func text(at path: String) -> String? {
        data(at: path).map { String(decoding: $0, as: UTF8.self) }
    }
}
