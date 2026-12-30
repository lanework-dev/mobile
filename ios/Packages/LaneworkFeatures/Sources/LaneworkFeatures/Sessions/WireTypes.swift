import LaneworkProtocol

/// `LaneworkStore` has a type with the same name, and `LaneworkProtocol` is also an enum, so
/// the wire snapshot gets its own name for files that import both modules.
public typealias WireSnapshot = TranscriptSnapshot
