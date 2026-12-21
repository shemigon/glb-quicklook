import Foundation

/// What this OS and this build can draw. The single owner of the supported-extension set.
public struct Capabilities: Sendable, Equatable {
    /// Drawn faithfully.
    public let supportedExtensions: Set<String>
    /// Drawn approximately or ignored without breaking the model; the UI shows "Approximate render".
    public let approximatedExtensions: Set<String>

    public init(supportedExtensions: Set<String>, approximatedExtensions: Set<String>) {
        self.supportedExtensions = supportedExtensions
        self.approximatedExtensions = approximatedExtensions
    }

    public static func current(
        os: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> Capabilities {
        preconditionFailure("C0 stub: W1")
    }
}
