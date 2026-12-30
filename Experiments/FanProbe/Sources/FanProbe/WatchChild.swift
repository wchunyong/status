import Darwin
import FanLink

/// The parent owns the child until waitpid reaps it. Only the heartbeat travels
/// across exec. In particular the watch must never retain a client or lock fd.
enum WatchChild {
    static func spawn(path: String, input: Int32) throws -> pid_t {
        let failure = ProbeError("Cannot start watch")
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw failure }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw failure }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0,
              posix_spawn_file_actions_adddup2(&actions, input, STDIN_FILENO) == 0 else { throw failure }
        var pid: pid_t = 0
        let result = path.withCString { executable in
            String(getpid()).withCString { parent in
                let args = [UnsafeMutablePointer(mutating: executable), UnsafeMutablePointer(mutating: parent), nil]
                return posix_spawn(&pid, executable, &actions, &attributes, args, [nil])
            }
        }
        guard result == 0, pid > 1 else { throw failure }
        return pid
    }

    /// No polling during the session. Allow normal EOF first, then handle a
    /// stopped child. Never signal a PID after losing ownership of it.
    static func reap(_ pid: pid_t) {
        guard pid > 1 else { return }
        var killed = false
        for attempt in 0 ..< 50 {
            let result = waitpid(pid, nil, WNOHANG)
            if result == pid || (result < 0 && errno != EINTR) { return }
            if result == 0, attempt >= 25, !killed {
                killed = kill(pid, SIGKILL) == 0
            }
            usleep(10000)
        }
    }
}
