import Darwin
import FanLink
import Foundation
import Security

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

func restorePending(_ id: UUID?) throws {
    try SessionLock.recover(id: id) {
        let smc = try SMC()
        _ = try smc.byte("F0Md")
        try smc.releaseFan()
    }
}

func workerExecutable(at path: String) throws -> URL {
    let url = try protectedHelper(at: path)
    var code: SecStaticCode?
    var requirement: SecRequirement?
    let rule = try FanIdentity.requirement(for: FanIdentity.helper)
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
          SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
          SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    else { throw ProbeError("Worker signature check failed") }
    return url
}

func runGuard(channel: FileHandle, low: Int, high: Int) throws {
    _ = try SessionCurve(low: low, high: high)
    let id = UUID()
    let child = Process()
    child.executableURL = try workerExecutable(at: CommandLine.arguments[0])
    child.standardInput = channel
    child.arguments = ["--worker", id.uuidString, String(low), String(high)]
    do {
        try supervise(child) { try restorePending(id) }
    } catch {
        try restorePending(id)
        throw error
    }
}
