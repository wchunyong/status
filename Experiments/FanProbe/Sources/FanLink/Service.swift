import Foundation
import Security

@objc public protocol FanService {
    func run(low: Int, high: Int, fixedRPM: Int, channel: FileHandle, reply: @escaping @Sendable (Bool) -> Void)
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
