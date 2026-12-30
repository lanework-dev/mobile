import LaneworkDesign
import LaneworkFeatures
import LaneworkPairing
import SwiftUI

/// Composition root: the pairing screen until a desktop is paired, then the shell. The app lock and
/// the privacy cover sit on top of both.
struct ContentView: View {
    @State private var services = AppEnvironment.make()
    @State private var restored = false
    @Environment(\.scenePhase) private var scenePhase

    private var model: AppModel { services.model }
    private var lock: AppLock { services.lock }

    var body: some View {
        ZStack {
            content
                .accessibilityHidden(lock.isLocked)
            // The app switcher snapshots the scene once it is no longer active: cover it always.
            if lock.isLocked || scenePhase != .active {
                PrivacyCover(
                    isLocked: lock.isLocked, isAuthenticating: lock.isAuthenticating,
                    unlockFailed: lock.unlockFailed,
                    onUnlock: { Task { await lock.unlock() } })
            }
        }
        .task { await activate() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                Task { await activate() }
            case .background:
                lock.sceneDidEnterBackground()
                // Bounded authorisation: the next connect and every command ask Face ID again.
                Task { await services.endAuthorization() }
            default:
                break
            }
        }
        .onChange(of: lock.isLocked) { _, locked in
            if !locked { Task { await opened() } }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .launching:
            ProgressView()
        case .unpaired:
            PairingView(model: model.pairing)
        case .paired(let desktop):
            AppShell(desktop: desktop, model: model)
        }
    }

    /// The scene became active (or the app launched): the lock asks when due; once open, the app
    /// restores or catches up. An unlock from the button arrives through `isLocked` instead.
    private func activate() async {
        let wasLocked = lock.isLocked
        let open = await lock.sceneDidBecomeActive()
        if open, !wasLocked { await opened() }
    }

    /// Nothing behind the lock loads, connects or asks Face ID before this.
    private func opened() async {
        if restored {
            await model.appDidBecomeActive()
        } else {
            restored = true
            await model.restore()
        }
    }
}
