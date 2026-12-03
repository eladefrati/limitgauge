import Foundation
import Testing

@Suite struct BuildCommitTests {
    static let script = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "tools/build-commit.sh")

    @discardableResult
    static func run(_ executable: String, _ arguments: [String], in dir: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(filePath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = dir
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func git(_ arguments: String..., in dir: URL) throws -> String {
        try run("/usr/bin/git", ["-c", "user.name=test", "-c", "user.email=test@example.com"] + arguments, in: dir)
    }

    static func stamp(_ dir: URL) throws -> String {
        try run("/bin/sh", [script.path], in: dir)
    }

    static func repo() throws -> (URL, String) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "build-commit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try git("init", "-q", in: dir)
        try "one\n".write(to: dir.appending(path: "file"), atomically: true, encoding: .utf8)
        try git("add", "file", in: dir)
        try git("commit", "-q", "-m", "one", in: dir)
        return (dir, try git("rev-parse", "--short", "HEAD", in: dir))
    }

    @Test func cleanTreeGivesShortHead() throws {
        let (dir, head) = try Self.repo()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(!head.isEmpty)
        #expect(try Self.stamp(dir) == head)
    }

    @Test func modifiedFileMarksDirty() throws {
        let (dir, head) = try Self.repo()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "two\n".write(to: dir.appending(path: "file"), atomically: true, encoding: .utf8)
        #expect(try Self.stamp(dir) == "\(head)-dirty")
    }

    @Test func untrackedFileMarksDirty() throws {
        let (dir, head) = try Self.repo()
        defer { try? FileManager.default.removeItem(at: dir) }
        try "new\n".write(to: dir.appending(path: "untracked"), atomically: true, encoding: .utf8)
        #expect(try Self.stamp(dir) == "\(head)-dirty")
    }

    @Test func noRepoGivesNothing() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "build-commit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try Self.stamp(dir) == "")
    }
}
