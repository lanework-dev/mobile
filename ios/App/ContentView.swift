import LaneworkDesign
import SwiftUI

struct ContentView: View {
    var body: some View {
        EmptyState(
            systemImage: "iphone.and.arrow.forward",
            title: "Not paired yet",
            message: "Pair with the Lanework desktop app to see your sessions here."
        )
    }
}

#Preview {
    ContentView()
}
