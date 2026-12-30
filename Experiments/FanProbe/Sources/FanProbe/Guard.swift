import Darwin
import Foundation

/// The worker owns all normal writes. Kill a stalled worker before resetting the fan.
func supervise(_ child: Process, timeout: Int32 = 5500, restore: () throws -> Void) throws {
    let pipe = Pipe()
    child.standardOutput = pipe
    let reader = pipe.fileHandleForReading
    defer { try? reader.close() }
    try child.run()
    var lease = GuardLease()
    var input = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
    var confirmed = false
    while poll(&input, 1, timeout) > 0 {
        var byte: UInt8 = 0
        guard read(input.fd, &byte, 1) == 1, (try? lease.accept(byte)) != nil else { break }
        if byte == 3 {
            confirmed = true
            break
        }
    }
    if !confirmed, child.isRunning { kill(child.processIdentifier, SIGKILL) }
    child.waitUntilExit()
    if lease.armed { try restore() }
    guard confirmed, child.terminationStatus == 0 else { throw ProbeError("Worker interrupted") }
}

extension SMC {
    func releaseFan() throws {
        try recover(mode: { try self.byte("F0Md") }, reset: { try self.setManual(false) }, pause: { usleep(150_000) })
    }
}

func runGuard(_ smc: SMC, arguments: [String]) throws {
    let path = "/private/var/run/status-fan-lab.lock"
    let lock = open(path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw ProbeError("Another session") }
    defer {
        unlink(path)
        close(lock)
    }
    // Prime a separate SMC connection and validate the mode key before arming.
    guard try smc.byte("F0Md") == 0 else { throw ProbeError("Not automatic") }
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--worker"] + arguments.dropFirst()
    try supervise(child) {
        try smc.releaseFan()
        print("Guard verified automatic mode")
    }
    print("Worker verified automatic mode")
}
