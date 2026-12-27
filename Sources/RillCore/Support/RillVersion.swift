#if os(macOS) && !arch(arm64)
    #error("Rill for Mac requires Apple silicon. Build for arm64.")
#endif

/// Shared by the app, CLI, packaging and update checks.
public enum RillVersion {
    public static let number = "1.0.0"
    public static let build = "14"
    public static let developmentSequence: Int? = nil
}
