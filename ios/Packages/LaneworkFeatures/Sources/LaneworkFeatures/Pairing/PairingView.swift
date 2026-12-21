import LaneworkDesign
import LaneworkPairing
import SwiftUI

/// The first screen of the app: scan or paste a pairing link, confirm, then
/// check the six digits against the Mac and wait for Allow.
public struct PairingView: View {
    @Bindable private var model: PairingModel
    private let embedded: Bool
    @FocusState private var pasteFocused: Bool

    /// `embedded` is for a screen pushed inside a navigation stack that already exists (adding another
    /// desktop): it brings no stack of its own, and the back button cancels. Alone (the first launch)
    /// it makes its own stack.
    public init(model: PairingModel, embedded: Bool = false) {
        self.model = model
        self.embedded = embedded
    }

    public var body: some View {
        if embedded {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
        Group {
            switch model.phase {
            case .confirming(let attempt):
                PairingConfirmation(link: attempt.link, onConnect: model.connect, onCancel: model.reset)
                    .task { await watchExpiry() }
            case .replacing(let attempt, let saved, let change):
                PairingReplaceWarning(
                    link: attempt.link, saved: saved, change: change,
                    onReplace: model.confirmReplacement, onCancel: model.reset
                )
                .task { await watchExpiry() }
            case .pairing(let attempt, let step):
                PairingProgress(link: attempt.link, step: step, onCancel: model.reset)
            case .failed(.pinMismatch):
                EmptyState(
                    systemImage: "exclamationmark.lock", title: "This is not your Mac",
                    message: PairingFailure.pinMismatch.message
                ) {
                    Button("Start over", action: model.reset).buttonStyle(.borderedProminent)
                }
            default:
                start
            }
        }
        .navigationTitle("Pair with your Mac")
        .navigationBarTitleDisplayMode(.inline)
        // The scanner is pushed too, so Back closes it. It follows `PairingModel.phase`, not a
        // `ShellRoute`: the first launch has no shell router, and a scan that succeeds must pop it itself.
        .navigationDestination(isPresented: scannerBinding) { scanner }
    }

    private var scannerBinding: Binding<Bool> {
        Binding(
            get: { model.phase == .scanning },
            set: { if !$0 { model.stopScanning() } }
        )
    }

    private var scanner: some View {
        QRScannerView { model.handleScanned($0) }
            .ignoresSafeArea()
            .navigationTitle("Scan QR")
            .navigationBarTitleDisplayMode(.inline)
    }

    private var start: some View {
        Form {
            if let message = model.securityUpdateMessage {
                Section {
                    Label(message, systemImage: "lock.rotation")
                        .font(LaneworkFont.secondary)
                }
            }
            Section {
                // A tap on the text drops the paste field's focus. Not a gesture on the Form: that one
                // swallowed the taps of "Scan QR" and "Continue" (see `testScanQRButtonOpensTheScanner`).
                PairingSteps()
                    .contentShape(Rectangle())
                    .onTapGesture { pasteFocused = false }
                Button("Scan QR", systemImage: "qrcode.viewfinder") {
                    pasteFocused = false
                    Task { await model.startScanning() }
                }
            }
            Section("Or paste the link") {
                TextField("lanework://pair", text: $model.pastedText)
                    .accessibilityIdentifier("pairing.link")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .focused($pasteFocused)
                    .onSubmit { model.submitPasted() }
                Button("Continue") { model.submitPasted() }
                    .accessibilityIdentifier("pairing.continue")
                    .disabled(model.pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if case .failed(let failure) = model.phase {
                Section {
                    Label(failure.message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Tone.critical.color)
                        .font(LaneworkFont.secondary)
                    if failure == .cameraDenied {
                        Button("Open Settings") { Self.openSystemSettings() }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onDisappear { pasteFocused = false }
    }

    private func watchExpiry() async {
        while !Task.isCancelled {
            model.refreshExpiry()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private static func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

/// The numbered steps on the Mac. The numbers sit in a column that grows with Dynamic Type, and a step
/// that wraps lines up under its text, not under its number. VoiceOver reads each as "Step 1, ...".
private struct PairingSteps: View {
    static let steps = [
        "Open Lanework on your Mac.",
        "Go to Settings, then Mobile.",
        "Click Add device.",
        "Scan the code it shows, or paste the link below.",
    ]

    @ScaledMetric(relativeTo: .subheadline) private var numberWidth: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .frame(minWidth: numberWidth, alignment: .trailing)
                        .accessibilityHidden(true)
                    Text(step)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(LaneworkFont.secondary)
                .foregroundStyle(Palette.secondaryText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Step \(index + 1), \(step)")
            }
        }
        .padding(.vertical, Space.xs)
    }
}

/// Shows which desktop the link names. Never shows the code or the pin.
private struct PairingConfirmation: View {
    let link: PairingLink
    let onConnect: () -> Void
    let onCancel: () -> Void

    var body: some View {
        Form {
            Section("Desktop") {
                LabeledContent("Name", value: link.name ?? link.host)
                LabeledContent("Address", value: "\(link.host):\(link.port)")
            }
            Section {
                Button("Connect", action: onConnect)
                    .accessibilityIdentifier("pairing.connect")
            } footer: {
                Text("You will check six digits on your Mac before it lets this iPhone in.")
            }
            Section {
                Button("Choose another link", role: .cancel, action: onCancel)
            }
        }
    }
}

/// The link names a Mac this iPhone already knows, with another key or address. Nothing has been
/// sent yet; replacing takes an explicit, destructive tap.
private struct PairingReplaceWarning: View {
    let link: PairingLink
    let saved: PinnedDesktop
    let change: DesktopReplacement
    let onReplace: () -> Void
    let onCancel: () -> Void

    var body: some View {
        Form {
            Section {
                Label(title, systemImage: symbol)
                    .font(LaneworkFont.title)
                    .foregroundStyle(change == .securityKey ? Tone.critical.color : Color.primary)
                Text(message)
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
            }
            Section {
                LabeledContent("Mac", value: saved.name)
                LabeledContent(
                    change == .address ? "Old address" : "Saved address", value: "\(saved.host):\(saved.port)"
                )
                LabeledContent(
                    change == .address ? "New address" : "Link address", value: "\(link.host):\(link.port)")
            }
            Section {
                Button(
                    replaceTitle, role: change == .securityKey ? .destructive : nil, action: onReplace
                )
                .accessibilityIdentifier("pairing.replace")
                Button("Cancel", role: .cancel, action: onCancel)
                    .accessibilityIdentifier("pairing.replace.cancel")
            }
        }
    }

    private var title: String {
        switch change {
        case .securityKey: "This replaces \(saved.name)"
        case .address: "This Mac is already paired"
        }
    }

    private var replaceTitle: String {
        switch change {
        case .securityKey: "Replace \(saved.name)"
        case .address: "Update \(saved.name)"
        }
    }

    private var symbol: String {
        change == .securityKey ? "exclamationmark.lock" : "arrow.triangle.swap"
    }

    private var message: String {
        switch change {
        case .securityKey:
            "Its security key changed. Replace it only if you reset Lanework on that Mac. "
                + "Otherwise another device may be posing as it, so cancel."
        case .address:
            "Its address changed. Updating replaces the saved address, then you check six digits on your Mac."
        }
    }
}

/// The running flow: connecting, waiting for the network, or the SAS and Allow.
private struct PairingProgress: View {
    let link: PairingLink
    let step: PairingStep
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: Space.l) {
            Spacer()
            content
            Spacer()
            Button("Cancel", role: .cancel, action: onCancel)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .connecting:
            waiting(title: "Connecting to your Mac", message: "This takes a moment.")
        case .allowingLocalNetwork:
            waiting(
                title: "Allow local network access",
                message: "Tap Allow when iOS asks, so Lanework can find your Mac on this network.")
        case .waitingForNetwork:
            VStack(spacing: Space.m) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Palette.secondaryText)
                    .accessibilityHidden(true)
                Text("Waiting for the network").font(LaneworkFont.title)
                Text(
                    "Your Mac is not reachable. Check that both are on the same network or on Tailscale. "
                        + "Trying again."
                )
                .font(LaneworkFont.secondary)
                .foregroundStyle(Palette.secondaryText)
                .multilineTextAlignment(.center)
                ProgressView()
            }
        case .waitingForAllow(let sas):
            VStack(spacing: Space.m) {
                Text("Check these numbers").font(LaneworkFont.title)
                Text(sas)
                    .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
                    .accessibilityLabel(sas.replacingOccurrences(of: " ", with: ", "))
                    .accessibilityIdentifier("pairing.sas")
                Text("They should match the numbers on your Mac. Then click Allow there.")
                    .font(LaneworkFont.secondary)
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
                ProgressView()
                Text("Waiting for \(link.name ?? link.host) to allow")
                    .font(LaneworkFont.caption)
                    .foregroundStyle(Palette.secondaryText)
            }
        }
    }

    private func waiting(title: String, message: String) -> some View {
        VStack(spacing: Space.m) {
            ProgressView()
            Text(title).font(LaneworkFont.title)
            Text(message)
                .font(LaneworkFont.secondary)
                .foregroundStyle(Palette.secondaryText)
                .multilineTextAlignment(.center)
        }
    }
}

#Preview("Pairing steps") {
    Form {
        Section {
            PairingSteps()
        }
    }
}

#Preview("Pairing steps, largest text") {
    Form {
        Section {
            PairingSteps()
        }
    }
    .environment(\.dynamicTypeSize, .accessibility3)
}
