import ServiceManagement
@testable import Status
import StatusCore
import XCTest

@MainActor
private final class FakeLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    var fails = false
    var requiresApproval = false
    var writes = 0

    func register() throws {
        writes += 1
        if fails { throw CocoaError(.fileWriteNoPermission) }
        status = requiresApproval ? .requiresApproval : .enabled
    }

    func unregister() throws {
        writes += 1
        if fails { throw CocoaError(.fileWriteNoPermission) }
        status = .notRegistered
    }
}

final class LoginItemTests: XCTestCase {
    @MainActor
    func testReconcileAtLaunchAndAfterExternalChangeWithoutRegistering() throws {
        try withModel { model, item, store in
            XCTAssertFalse(model.value.launchAtLogin)
            XCTAssertFalse(store.load().launchAtLogin)
            item.status = .enabled
            model.refreshLoginItem()
            XCTAssertTrue(model.value.launchAtLogin)
            XCTAssertTrue(store.load().launchAtLogin)
            XCTAssertEqual(item.writes, 0)
        }
    }

    @MainActor
    func testRegisterAndUnregisterFailuresReflectSystemAndCanRetry() throws {
        try withModel { model, item, store in
            item.fails = true
            model.setLaunchAtLogin(true)
            XCTAssertFalse(model.value.launchAtLogin)
            XCTAssertFalse(store.load().launchAtLogin)
            XCTAssertNotNil(model.loginItemMessage)
            item.fails = false
            model.setLaunchAtLogin(true)
            XCTAssertTrue(store.load().launchAtLogin)
            XCTAssertNil(model.loginItemMessage)
            item.fails = true
            model.setLaunchAtLogin(false)
            XCTAssertTrue(model.value.launchAtLogin)
            XCTAssertTrue(store.load().launchAtLogin)
            XCTAssertNotNil(model.loginItemMessage)
            item.fails = false
            model.setLaunchAtLogin(false)
            XCTAssertFalse(store.load().launchAtLogin)
        }
    }

    @MainActor
    func testApprovalIsNotEnabledUntilUserAllowsLogin() throws {
        try withModel { model, item, store in
            item.requiresApproval = true
            model.setLaunchAtLogin(true)
            XCTAssertFalse(store.load().launchAtLogin)
            XCTAssertNotNil(model.loginItemMessage)
            model.setLaunchAtLogin(true)
            XCTAssertEqual(item.writes, 1)
            item.status = .enabled
            model.refreshLoginItem()
            XCTAssertTrue(model.value.launchAtLogin)
            XCTAssertNil(model.loginItemMessage)
            item.status = .notFound
            model.refreshLoginItem()
            XCTAssertFalse(store.load().launchAtLogin)
            XCTAssertNotNil(model.loginItemMessage)
        }
    }

    @MainActor
    func testNotFoundKeepsRegistrationErrorAndOffersRecovery() throws {
        try withModel { model, item, store in
            item.status = .notFound
            item.fails = true
            model.setLaunchAtLogin(true)
            XCTAssertTrue(model.loginItemMessage?.contains(CocoaError(.fileWriteNoPermission).localizedDescription) == true)
            XCTAssertFalse(store.load().launchAtLogin)
            XCTAssertTrue(model.loginItemMessage?.contains("旧的 Status") == true)
            item.fails = false
            model.setLaunchAtLogin(true)
            XCTAssertTrue(store.load().launchAtLogin)
            XCTAssertNil(model.loginItemMessage)
        }
    }

    @MainActor
    func testDevelopmentBuildCannotClaimLoginItem() throws {
        XCTAssertTrue(InstalledLoginItem.isInstalled(URL(fileURLWithPath: "/Applications/Status.app")))
        let dev = InstalledLoginItem(url: URL(fileURLWithPath: "/tmp/build/Status.app"))
        XCTAssertFalse(dev.canManage)
        if !dev.canManage {
            XCTAssertThrowsError(try dev.register())
            XCTAssertThrowsError(try dev.unregister())
        }
    }

    @MainActor
    private func withModel(_ check: (SettingsModel, FakeLoginItem, SettingsStore) -> Void) throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        var stale = StatusSettings()
        stale.launchAtLogin = true
        store.save(stale)
        let item = FakeLoginItem()
        check(SettingsModel(store: store, loginItem: item), item, store)
    }
}
