import LaneworkDesign
import LaneworkFeatures
import SwiftUI

/// Composition root: the pairing screen until a desktop is paired, then the tabs.
struct ContentView: View {
    @State private var model = AppEnvironment.makeModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch model.phase {
            case .launching:
                ProgressView()
            case .unpaired:
                PairingView(model: model.pairing)
            case .paired(let desktop):
                AppShell(desktop: desktop, model: model)
            }
        }
        .task { await model.restore() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.appDidBecomeActive() } }
        }
    }
}
