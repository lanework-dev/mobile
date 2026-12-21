import Foundation
import Testing

@testable import LaneworkPairing

/// A throwaway defaults domain per test.
private func freshDefaults() -> (UserDefaults, String) {
    let name = "lanework.test.\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, name)  // swiftlint:disable:this force_unwrapping
}

private struct WipeFailed: Error {}

@Suite("First launch Keychain reset")
struct FirstLaunchResetTests {
    @Test func aNewInstallWipesOnceAndWritesTheFlag() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var wipes = 0
        let reset = FirstLaunchReset(defaults: defaults, hasEarlierData: { false })
        #expect(reset.run { wipes += 1 } == .wiped)
        #expect(reset.state == .done)
        #expect(reset.run { wipes += 1 } == .alreadyDone)
        #expect(wipes == 1)
    }

    @Test func anUpgradeFromABuildWithoutTheFlagNeverWipes() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        var wipes = 0
        let reset = FirstLaunchReset(defaults: defaults, hasEarlierData: { true })
        #expect(reset.run { wipes += 1 } == .upgradeKept)
        #expect(reset.state == .done)
        // Later launches never wipe either, even if the earlier data went away.
        let later = FirstLaunchReset(defaults: defaults, hasEarlierData: { false })
        #expect(later.run { wipes += 1 } == .alreadyDone)
        #expect(wipes == 0)
    }

    @Test func aFlagAlreadyThereNeverAsksAboutEarlierData() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("done", forKey: FirstLaunchReset.defaultKey)
        var asked = false
        let reset = FirstLaunchReset(
            defaults: defaults,
            hasEarlierData: {
                asked = true
                return false
            })
        #expect(reset.run { Issue.record("wiped on an upgrade") } == .alreadyDone)
        #expect(!asked)
    }

    @Test func aFailedWipeIsTriedAgainOnTheNextLaunch() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let reset = FirstLaunchReset(defaults: defaults, hasEarlierData: { false })
        #expect(reset.run { throw WipeFailed() } == .wipeFailed)
        #expect(reset.state == .resetPending)
        // The store file now exists, but the pending reset still runs.
        let next = FirstLaunchReset(defaults: defaults, hasEarlierData: { true })
        var wipes = 0
        #expect(next.run { wipes += 1 } == .wiped)
        #expect(wipes == 1)
        #expect(next.state == .done)
    }

    @Test func aSavedSelectionCountsAsEarlierData() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("desktop-1", forKey: "dev.lanework.mobile.selected-desktop")
        #expect(FirstLaunchReset.sandboxHasEarlierData(defaults: defaults))
    }
}
