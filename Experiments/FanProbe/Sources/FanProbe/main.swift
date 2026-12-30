import Darwin
import FanLink
import Foundation

do {
    let args = Array(CommandLine.arguments.dropFirst())
    guard geteuid() == 0 else { throw ProbeError("Requires system launch") }
    if args.first == "--worker" {
        try runWorker(SMC(), arguments: args)
    } else if args.isEmpty {
        try serve()
    } else if args == ["--recover"] {
        try restorePending(nil)
    } else {
        throw ProbeError("Invalid service request")
    }
} catch is SessionLock.InvalidMarker {
    // A malformed marker cannot be repaired by relaunching. Leave it blocking new sessions.
    FileHandle.standardError.write(Data("Invalid recovery marker\n".utf8))
    exit(CommandLine.arguments.count == 1 ? 0 : 1)
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
