import Darwin

/// Only an acknowledged lease can expire. EOF means the service released its
/// socket or exited. In either case there is no live writer to interrupt.
func watch(fd: Int32, timeout: Int32 = 5500) -> Bool {
    var armed = false
    var input = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    while true {
        let count = poll(&input, 1, timeout)
        if count < 0, errno == EINTR { continue }
        guard count == 1 else { return !armed }
        var pulse: UInt8 = 0
        let received = recv(fd, &pulse, 1, MSG_DONTWAIT)
        if received == 0 { return true }
        guard received == 1, pulse == 1 else { return !armed }
        guard send(fd, &pulse, 1, MSG_DONTWAIT) == 1 else { return !armed }
        armed = true
    }
}

private let owner = getppid()
guard owner > 1, geteuid() == 0, CommandLine.arguments == [CommandLine.arguments[0], String(owner)] else { exit(1) }
signal(SIGPIPE, SIG_IGN)
if !watch(fd: STDIN_FILENO), getppid() == owner {
    // launchd restarts the service, which recovers the locked marker first.
    kill(owner, SIGKILL)
}
