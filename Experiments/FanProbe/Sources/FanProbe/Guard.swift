import Darwin
import FanLink
import Foundation
import Security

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

/// A launchd BundleProgram can supply a relative argv[0]. Locate the actual
/// running image before validating both protected paths and the watch signature.
func serviceExecutablePath() throws -> String {
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let length = proc_pidpath(getpid(), &buffer, UInt32(buffer.count))
    guard length > 0, length < buffer.count, let path = String(validatingCString: buffer) else {
        throw ProbeError("Missing service executable")
    }
    return path
}

func watchExecutable(at path: String) throws -> URL {
    let service = try protectedHelper(at: path)
    let watch = service.deletingLastPathComponent().appendingPathComponent("FanWatch")
    let url = try protectedHelper(at: watch.path, name: "FanWatch")
    var code: SecStaticCode?
    var requirement: SecRequirement?
    let rule = try FanIdentity.requirement(for: FanIdentity.watch)
    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
          SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
          SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    else { throw ProbeError("Watch signature check failed") }
    return url
}

/// No watchdog survives a session. Never wait indefinitely for a stopped child.
func withWatch<T>(_ body: (FanLink) throws -> T) throws -> T {
    let (peer, endpoint) = try FanLink.pair()
    let child = Process()
    child.executableURL = try watchExecutable(at: serviceExecutablePath())
    child.standardInput = endpoint
    child.arguments = [String(getpid())]
    let exited = DispatchSemaphore(value: 0)
    child.terminationHandler = { _ in exited.signal() }
    try child.run()
    try? endpoint.close()
    defer {
        peer.stop()
        if exited.wait(timeout: .now() + .milliseconds(250)) == .timedOut, child.isRunning {
            kill(child.processIdentifier, SIGKILL)
        }
    }
    return try body(peer)
}
