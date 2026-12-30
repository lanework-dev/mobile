import AVFoundation

/// Where camera permission stands, without the AVFoundation types.
public enum CameraAccess: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
}

/// Reads and asks for camera permission. A protocol so tests can fake it.
public protocol CameraAuthorizing: Sendable {
    func status() -> CameraAccess
    func requestAccess() async -> Bool
}

public struct SystemCameraAuthorizer: CameraAuthorizing {
    public init() {}

    public func status() -> CameraAccess {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    public func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }
}
