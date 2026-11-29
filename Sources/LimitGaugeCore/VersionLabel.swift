public enum VersionLabel {
    /// The `Info.plist` key `make app` writes the build's commit to.
    public static let commitKey = "LimitgaugeCommit"

    public static func text(version: String?, commit: String?) -> String {
        let base = "limitgauge \(version ?? "dev")"
        guard let commit, !commit.isEmpty else { return base }
        return "\(base) (\(commit))"
    }
}
