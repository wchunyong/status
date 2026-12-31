import Foundation
import Security
import XPC

/// The privileged boundary accepts only a bounded plan and a connected Unix socket.
public struct FanRequest: Sendable {
    public let low: Int
    public let high: Int
    public let fixedRPM: Int
    public let link: FanLink

    public static func message(low: Int, high: Int, fixedRPM: Int, channel: FileHandle) -> xpc_object_t {
        let message = xpc_dictionary_create_empty()
        xpc_dictionary_set_int64(message, "low", Int64(low))
        xpc_dictionary_set_int64(message, "high", Int64(high))
        xpc_dictionary_set_int64(message, "rpm", Int64(fixedRPM))
        xpc_dictionary_set_fd(message, "channel", channel.fileDescriptor)
        return message
    }

    public init?(_ message: xpc_object_t) {
        guard xpc_get_type(message) == XPC_TYPE_DICTIONARY else { return nil }
        func number(_ key: String) -> Int? {
            guard let value = xpc_dictionary_get_value(message, key), xpc_get_type(value) == XPC_TYPE_INT64 else { return nil }
            return Int(exactly: xpc_int64_get_value(value))
        }
        guard let low = number("low"), (40 ... 55).contains(low),
              let high = number("high"), (75 ... 90).contains(high),
              let rpm = number("rpm"), rpm == 0 || (1350 ... 2500).contains(rpm),
              let channel = xpc_dictionary_get_value(message, "channel"), xpc_get_type(channel) == XPC_TYPE_FD
        else { return nil }
        let fd = xpc_dictionary_dup_fd(message, "channel")
        guard fd >= 0, let link = try? FanLink(channel: FileHandle(fileDescriptor: fd, closeOnDealloc: true)) else { return nil }
        self.low = low
        self.high = high
        fixedRPM = rpm
        self.link = link
    }
}

public enum FanIdentity {
    #if FAN_LOCAL_STATUS
        public static let app = "com.wchunyong.status"
        public static let sessionSeconds: Int? = nil
    #elseif FAN_QUALIFICATION
        public static let app = "com.wchunyong.status.fanlab.trial6"
        public static let sessionSeconds: Int? = 180
    #else
        public static let app = "com.wchunyong.status.fanlab"
        public static let sessionSeconds: Int? = 60
    #endif
    public static let watch = app + ".watch"
    public static let helper = app + ".helper"

    /// Check the audit token attached to this exact message, never a PID lookup.
    /// The system's string-based XPC peer matcher leaks a rich error on macOS 27.
    public static func accepts(_ message: xpc_object_t, requirement: String) -> Bool {
        var code: SecCode?
        var rule: SecRequirement?
        guard !requirement.isEmpty, xpc_get_type(message) == XPC_TYPE_DICTIONARY,
              SecCodeCreateWithXPCMessage(message, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule
        else { return false }
        return SecCodeCheckValidity(code, [], rule) == errSecSuccess
    }

    public static func requirement(for identifier: String) throws -> String {
        var code: SecCode?
        var current: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &current) == errSecSuccess, let current,
              SecCodeCopySigningInformation(current, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { throw ProbeError("No signing identity") }
        return try requirement(for: identifier, team: (info as NSDictionary?)?[kSecCodeInfoTeamIdentifier] as? String)
    }

    static func requirement(for identifier: String, team: String?) throws -> String {
        guard identifier == app || identifier == helper || identifier == watch, let team, team.utf8.count == 10,
              team.utf8.allSatisfy({ (65 ... 90).contains($0) || (48 ... 57).contains($0) })
        else { throw ProbeError("Untrusted signing identity") }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}

/// standardizedFileURL maps existing /private/var paths to /var. Validate lexical components only.
func isCanonicalPath(_ path: String) -> Bool {
    path.hasPrefix("/") && path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        .allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
}

public func protectedHelper(at path: String, name: String = "FanProbe") throws -> URL {
    let url = URL(fileURLWithPath: path)
    let base = path.hasPrefix("/Applications/") ? "/Applications" : "/private/var/run"
    guard path.hasPrefix(base + "/"), isCanonicalPath(path),
          ["FanProbe", "FanWatch"].contains(name), url.lastPathComponent == name
    else { throw ProbeError("Unsupported install location") }
    var item = url
    while item.path != base {
        var info = stat()
        guard lstat(item.path, &info) == 0, info.st_uid == 0, info.st_mode & 0o022 == 0,
              info.st_mode & S_IFMT == (item == url ? S_IFREG : S_IFDIR)
        else { throw ProbeError("Install the signed app with root ownership") }
        item.deleteLastPathComponent()
    }
    return url
}
