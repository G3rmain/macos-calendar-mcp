import Darwin
import Foundation

// Private but long-stable API (used by Terminal, iTerm2, Chromium, LLDB): the spawned child stops
// inheriting its parent's TCC "responsibility". Without it, macOS would attribute Calendar access to
// the MCP client (e.g. Claude.app), which does not declare NSCalendarsUsageDescription, and deny it.
// With it, TCC evaluates this app by its own bundle id, Info.plist and code signature.
@_silgen_name("responsibility_spawnattrs_setdisclaim")
private func responsibility_spawnattrs_setdisclaim(
    _ attrs: UnsafeMutablePointer<posix_spawnattr_t?>, _ disclaim: Int32
) -> Int32

private var childPID: pid_t = 0

enum Launcher {
    static let childMarker = "CALENDAR_MCP_CHILD"

    /// Re-executes this binary as its own responsible process, sharing stdin/stdout/stderr,
    /// and exits with the child's status.
    static func relaunchAsResponsibleProcess() -> Never {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        _ = responsibility_spawnattrs_setdisclaim(&attr, 1)

        let path = Bundle.main.executablePath ?? CommandLine.arguments[0]
        var environment = ProcessInfo.processInfo.environment
        environment[childMarker] = "1"
        let argv = ([path] + CommandLine.arguments.dropFirst()).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]

        let result = posix_spawn(&childPID, path, nil, &attr, argv, envp)
        posix_spawnattr_destroy(&attr)
        if result != 0 {
            fputs("calendar-mcp: could not relaunch (\(String(cString: strerror(result))))\n", stderr)
            exit(1)
        }

        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s) { sig in if childPID > 0 { kill(childPID, sig) } }
        }

        var status: Int32 = 0
        while waitpid(childPID, &status, 0) == -1 && errno == EINTR {}
        if status & 0x7f == 0 { exit((status >> 8) & 0xff) }
        exit(128 + (status & 0x7f))
    }
}
