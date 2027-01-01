import Foundation
import Testing

@testable import LaneworkFeatures

struct FakeCamera: CameraAuthorizing {
    var current: CameraAccess
    var grants = false
    func status() -> CameraAccess { current }
    func requestAccess() async -> Bool { grants }
}

@MainActor
@Suite("Pairing model", .timeLimit(.minutes(3)))
struct PairingModelTests {
    @Test func aValidPastedLinkLeadsToConfirmation() {
        let model = PairingModel(camera: FakeCamera(current: .authorized))
        model.pastedText = validLink
        model.submitPasted()
        guard case .confirming(let attempt) = model.phase else {
            Issue.record("expected confirming")
            return
        }
        #expect(attempt.link.host == "mac.example.ts.net")
        #expect(model.pastedText.isEmpty)
    }

    @Test func anInvalidLinkFails() {
        let model = PairingModel(camera: FakeCamera(current: .authorized))
        model.pastedText = "https://example.com"
        model.submitPasted()
        guard case .failed(.invalidLink) = model.phase else {
            Issue.record("expected invalid link")
            return
        }
    }

    @Test func aStaleConfirmationExpires() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = FakeClock(start)
        let model = PairingModel(camera: FakeCamera(current: .authorized), now: { clock.value })
        model.pastedText = validLink
        model.submitPasted()
        clock.value = start.addingTimeInterval(900)
        model.refreshExpiry()
        #expect(model.phase == .failed(.expiredLink))
    }

    @Test func deniedCameraShowsAMessage() async {
        let model = PairingModel(camera: FakeCamera(current: .denied))
        await model.startScanning()
        #expect(model.phase == .failed(.cameraDenied))
    }

    @Test func restrictedCameraShowsAMessage() async {
        let model = PairingModel(camera: FakeCamera(current: .restricted))
        await model.startScanning()
        #expect(model.phase == .failed(.cameraRestricted))
    }

    @Test func scannedTextIsIgnoredUnlessScanning() async {
        let model = PairingModel(camera: FakeCamera(current: .authorized))
        model.handleScanned(validLink)
        #expect(model.phase == .idle)
        await model.startScanning()
        model.handleScanned(validLink)
        guard case .confirming = model.phase else {
            Issue.record("expected confirming")
            return
        }
    }
}
