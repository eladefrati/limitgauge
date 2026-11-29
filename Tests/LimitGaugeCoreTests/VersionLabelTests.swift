import Testing
@testable import LimitGaugeCore

@Suite struct VersionLabelTests {
    @Test func versionAndCommit() {
        #expect(VersionLabel.text(version: "2026.11.12", commit: "ab12cd3") == "limitgauge 2026.11.12 (ab12cd3)")
        #expect(VersionLabel.text(version: "2026.11.12", commit: "ab12cd3-dirty") == "limitgauge 2026.11.12 (ab12cd3-dirty)")
    }

    @Test func versionAloneWithoutCommit() {
        #expect(VersionLabel.text(version: "2026.11.12", commit: nil) == "limitgauge 2026.11.12")
        #expect(VersionLabel.text(version: "2026.11.12", commit: "") == "limitgauge 2026.11.12")
    }

    @Test func devWithoutVersion() {
        #expect(VersionLabel.text(version: nil, commit: nil) == "limitgauge dev")
        #expect(VersionLabel.text(version: nil, commit: "ab12cd3") == "limitgauge dev (ab12cd3)")
    }
}
