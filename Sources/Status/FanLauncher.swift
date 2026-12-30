#if FAN_LAB
    import Foundation

    /// Local lab builds only. The administrator command runs a pinned copy in a
    /// private root-owned directory. No login item, launch daemon or saved password.
    struct FanLauncher {
        let path: String
        let digest: String

        static var bundled: Self? {
            guard let path = Bundle.main.path(forAuxiliaryExecutable: "FanProbe"),
                  let digest = Bundle.main.object(forInfoDictionaryKey: "FanProbeSHA256") as? String,
                  digest.count == 64, digest.allSatisfy(\.isHexDigit) else { return nil }
            return Self(path: path, digest: digest)
        }

        func read() -> String {
            execute(path, []).split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        }

        func launch(_ id: UUID, _ thresholds: (Int, Int)) -> Bool {
            let script = #"""
            on run argv
              set src to quoted form of item 1 of argv
              set cmd to "set -eu
            umask 077
            d=$(/usr/bin/mktemp -d /private/var/run/status-fan.XXXXXXXX)
            trap '/bin/rm -f \"$d/FanProbe\"; /bin/rmdir \"$d\"' EXIT
            /usr/bin/install -m 500 " & src & " \"$d/FanProbe\"
            test \"$(/usr/bin/openssl dgst -sha256 < \"$d/FanProbe\")\" = \#(digest)
            if ! \"$d/FanProbe\" --guard \#(id.uuidString) \#(thresholds.0) \#(thresholds.1); then
              \"$d/FanProbe\" --recover \#(id.uuidString)
            fi"
              with timeout of 180 seconds
                return do shell script cmd with administrator privileges
              end timeout
            end run
            """#
            return execute("/usr/bin/osascript", ["-e", script, path]).contains("verified automatic mode")
        }

        private func execute(_ file: String, _ arguments: [String]) -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: file)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            do { try process.run() } catch { return "" }
            let result = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return "" }
            return String(data: result, encoding: .utf8) ?? ""
        }
    }
#endif
