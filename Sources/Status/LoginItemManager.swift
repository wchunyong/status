import Foundation
import ServiceManagement

@MainActor
protocol LoginItemService {
    var canManage: Bool { get }
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension LoginItemService {
    var canManage: Bool {
        true
    }
}

@MainActor
struct InstalledLoginItem: LoginItemService {
    let url: URL
    var canManage: Bool {
        Self.isInstalled(url)
    }

    var status: SMAppService.Status {
        canManage ? SMAppService.mainApp.status : .notFound
    }

    static func isInstalled(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        let parent = path.deletingLastPathComponent().path
        return path.pathExtension == "app" && (parent == "/Applications" || parent == NSHomeDirectory() + "/Applications")
    }

    func register() throws {
        guard canManage else { throw CocoaError(.fileNoSuchFile) }
        try SMAppService.mainApp.register()
    }

    func unregister() throws {
        guard canManage else { throw CocoaError(.fileNoSuchFile) }
        try SMAppService.mainApp.unregister()
    }
}
