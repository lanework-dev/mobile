import LaneworkPairing

extension PairingModel {
    /// The device key was replaced: the pairing screen says so until a Mac is paired again.
    public func noteSecurityUpdate() {
        securityNotice?.markPending()
        securityUpdateMessage = SecurityUpdateNotice.message
    }
}
