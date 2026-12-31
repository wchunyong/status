import AppKit
import Combine
import StatusCore

enum SettingsMessage: Codable {
    case present(StatusSettings, canManageLogin: Bool, message: String?)
    case login(Bool?)
    case loginResult(Bool, message: String?)
    case front
    case settings(StatusSettings)
    #if FAN_LAB
        case fan(FanAction)
        case update(FanPanelState)
    #endif
}

/// Duplex, inherited socket. No listening address, shared files, blocking writes or polling.
/// A short write closes the session rather than allowing a partial command to be executed.
@MainActor
final class SettingsChannel {
    private let handle: FileHandle
    private let source: DispatchSourceRead
    private var buffer = Data()
    private var closed = false
    private var onDisconnect: (() -> Void)?
    private static let limit = 16384

    static func pair() throws -> (SettingsChannel, FileHandle) {
        var fds: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0 else { throw CocoaError(.fileReadUnknown) }
        let first = FileHandle(fileDescriptor: fds[0], closeOnDealloc: true)
        let second = FileHandle(fileDescriptor: fds[1], closeOnDealloc: true)
        guard fcntl(fds[1], F_SETFD, FD_CLOEXEC) == 0 else { throw CocoaError(.fileReadUnknown) }
        return try (SettingsChannel(first), second)
    }

    init(_ handle: FileHandle) throws {
        let fd = handle.fileDescriptor
        var address = sockaddr()
        var length = socklen_t(MemoryLayout<sockaddr>.size)
        var one: Int32 = 1
        guard getpeername(fd, &address, &length) == 0, address.sa_family == AF_UNIX,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one))) == 0
        else { throw CocoaError(.fileReadUnknown) }
        self.handle = handle
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { try? handle.close() }
        source.activate()
    }

    func listen(_ receive: @escaping (SettingsMessage) -> Void, disconnected: @escaping () -> Void) {
        precondition(onDisconnect == nil)
        onDisconnect = disconnected
        source.setEventHandler { [weak self] in
            guard let self, !closed else { return }
            var bytes = [UInt8](repeating: 0, count: 4096)
            let count = recv(handle.fileDescriptor, &bytes, bytes.count, MSG_DONTWAIT)
            if count < 0, errno == EAGAIN || errno == EINTR { return }
            guard count > 0 else {
                disconnect()
                return
            }
            buffer.append(contentsOf: bytes.prefix(count))
            while let end = buffer.firstIndex(of: 10) {
                guard let message = try? JSONDecoder().decode(SettingsMessage.self, from: buffer[..<end]) else {
                    disconnect()
                    return
                }
                buffer.removeSubrange(...end)
                receive(message)
            }
            if buffer.count > Self.limit {
                disconnect()
            }
        }
    }

    @discardableResult
    func send(_ message: SettingsMessage) -> Bool {
        guard !closed, var data = try? JSONEncoder().encode(message), data.count < Self.limit else { return false }
        data.append(10)
        let count = data.withUnsafeBytes { Darwin.send(handle.fileDescriptor, $0.baseAddress, $0.count, MSG_DONTWAIT) }
        if count != data.count {
            disconnect()
            return false
        }
        return true
    }

    private func disconnect() {
        let notify = onDisconnect
        close()
        notify?()
    }

    func close() {
        guard !closed else { return }
        closed = true
        onDisconnect = nil
        shutdown(handle.fileDescriptor, SHUT_RDWR)
        source.cancel()
    }
}

/// Only this side of the socket owns the sampler, preferences and fan session.
@MainActor
final class SettingsProcess {
    private let task = Process()
    private let channel: SettingsChannel
    var onClose: (() -> Void)?
    #if FAN_LAB
        private var subscription: AnyCancellable?
    #endif

    init(model: SettingsModel) throws {
        let (parent, child) = try SettingsChannel.pair()
        channel = parent
        defer { try? child.close() }
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/StatusSettings.app")
        guard let executable = Bundle(url: url)?.executableURL else { throw CocoaError(.executableNotLoadable) }
        task.executableURL = executable
        task.arguments = [SettingsClient.argument]
        task.standardInput = child
        try task.run()
        model.refreshLoginItem()
        let initial = SettingsMessage.present(model.value, canManageLogin: model.canManageLoginItem,
                                              message: model.loginItemMessage)
        guard channel.send(initial) else {
            throw CocoaError(.fileWriteUnknown)
        }
        channel.listen { [weak self] message in
            switch message {
            case var .settings(settings):
                settings.launchAtLogin = model.value.launchAtLogin
                settings.screenAlwaysOn = model.value.screenAlwaysOn
                if model.value != settings { model.value = settings }
            case let .login(active):
                if let active { model.setLaunchAtLogin(active) } else { model.refreshLoginItem() }
                self?.channel.send(.loginResult(model.value.launchAtLogin, message: model.loginItemMessage))
            #if FAN_LAB
                case let .fan(action): self?.handle(action)
            #endif
            default: break
            }
        } disconnected: { [weak self] in self?.onClose?() }
    }

    #if FAN_LAB
        private func handle(_ action: FanAction) {
            let fan = FanLabModel.shared
            if case .hide = action {
                subscription = nil
                return
            }
            if subscription == nil {
                subscription = fan.objectWillChange.receive(on: DispatchQueue.main)
                    .map { FanPanelState(fan) }.removeDuplicates()
                    .sink { [weak self] state in self?.channel.send(.update(state)) }
            }
            fan.perform(action)
            channel.send(.update(FanPanelState(fan)))
        }
    #endif

    func show() -> Bool {
        task.isRunning && channel.send(.front)
    }

    func close() {
        channel.close()
    }
}

/// Runs only in the temporary window process. EOF also closes the window if Status dies.
@MainActor
final class SettingsClient: NSObject, NSApplicationDelegate {
    static let argument = "--settings-window"
    private var window: SettingsWindowController?
    private var channel: SettingsChannel?

    private var model: SettingsModel?

    func applicationDidFinishLaunching(_: Notification) {
        guard CommandLine.arguments.dropFirst().first == Self.argument,
              let channel = try? SettingsChannel(.standardInput) else { exit(1) }
        self.channel = channel
        channel.listen { [weak self, weak channel] message in
            guard let self, let channel else { return }
            switch message {
            case let .present(value, canManage, note):
                guard model == nil else { return }
                let settings = SettingsModel(store: SettingsStore(), remote: channel,
                                             initial: value, canManage: canManage, message: note)
                model = settings
                #if FAN_LAB
                    settings.fanPanel = FanPanel { [weak channel] in channel?.send(.fan($0)) }
                #endif
                let controller = SettingsWindowController(settingsModel: settings)
                window = controller
                controller.onClose = { NSApp.terminate(nil) }
                controller.show()
            case let .loginResult(enabled, note):
                model?.updateLogin(enabled, message: note)
            case .front: window?.show()
            #if FAN_LAB
                case let .update(state): model?.fanPanel.state = state
            #endif
            default: break
            }
        } disconnected: { NSApp.terminate(nil) }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        window?.show()
        return false
    }
}
