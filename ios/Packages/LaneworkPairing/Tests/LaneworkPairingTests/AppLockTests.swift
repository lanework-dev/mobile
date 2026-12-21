import Foundation
import Testing

@testable import LaneworkPairing

/// Scripted Face ID: answers in order, counts the checks.
@MainActor
private final class FakeCheck {
    var answers: [Bool] = []
    private(set) var shown = 0

    func ask() -> Bool {
        shown += 1
        return answers.isEmpty ? true : answers.removeFirst()
    }
}

@MainActor
@Suite("App lock")
struct AppLockTests {
    private func lock(required: @escaping () -> Bool, _ check: FakeCheck) -> AppLock {
        AppLock(isRequired: required, authenticate: { check.ask() })
    }

    @Test func opensLockedAndAsksOnceWhenActive() async {
        let check = FakeCheck()
        let lock = lock(required: { true }, check)
        #expect(lock.isLocked)
        #expect(await lock.sceneDidBecomeActive())
        #expect(!lock.isLocked)
        #expect(check.shown == 1)
    }

    @Test func offOpensUnlockedAndNeverAsks() async {
        let check = FakeCheck()
        let lock = lock(required: { false }, check)
        #expect(!lock.isLocked)
        #expect(await lock.sceneDidBecomeActive())
        lock.sceneDidEnterBackground()
        #expect(!lock.isLocked)
        #expect(await lock.sceneDidBecomeActive())
        #expect(check.shown == 0)
    }

    @Test func locksAgainInTheBackgroundAndAsksOnReturn() async {
        let check = FakeCheck()
        let lock = lock(required: { true }, check)
        await lock.sceneDidBecomeActive()
        lock.sceneDidEnterBackground()
        #expect(lock.isLocked)
        #expect(await lock.sceneDidBecomeActive())
        #expect(check.shown == 2)
    }

    @Test func aCancelledCheckIsNotRepeatedByItself() async {
        let check = FakeCheck()
        check.answers = [false]
        let lock = lock(required: { true }, check)
        #expect(await !lock.sceneDidBecomeActive())
        #expect(lock.unlockFailed)
        // The prompt made the scene inactive and active again: no second prompt by itself.
        #expect(await !lock.sceneDidBecomeActive())
        #expect(check.shown == 1)
        // The Unlock button asks.
        await lock.unlock()
        #expect(!lock.isLocked)
        #expect(!lock.unlockFailed)
        #expect(check.shown == 2)
    }

    @Test func unlockDoesNothingWhenOpen() async {
        let check = FakeCheck()
        let lock = lock(required: { false }, check)
        await lock.unlock()
        #expect(check.shown == 0)
    }

    @Test func turningTheSettingOnLocksAtTheNextBackground() async {
        let check = FakeCheck()
        var required = false
        let lock = lock(required: { required }, check)
        #expect(!lock.isLocked)
        required = true
        lock.sceneDidEnterBackground()
        #expect(lock.isLocked)
    }

    @Test func theSettingIsOnByDefault() {
        let name = "lanework.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!  // swiftlint:disable:this force_unwrapping
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppLockSettings(defaults: defaults)
        #expect(settings.requireFaceID)
        settings.requireFaceID = false
        #expect(!AppLockSettings(defaults: defaults).requireFaceID)
    }
}
