import Foundation
import SQLite3
import Synchronization
import Testing
@testable import LimitGaugeCore

/// The shape of a live response on 2026-12-03, with synthetic values and no account fields.
private func response(_ fields: String) -> Data {
    Data("{\(fields),\"hasAvailableUsage\":true,\"isUnified\":true,\"prepaidAvailableCents\":\"0\"}".utf8)
}

@Suite struct GrokUsageDecodingTests {
    @Test func decodesWeeklyPercentResetAndPlan() throws {
        let fetched = Date(timeIntervalSince1970: 1)
        let reading = try GrokUsageReader.decode(response("""
        "usagePercent":12.4,"nextResetTimestampUtc":"2030-01-10T22:00:00.123Z",
        "grokPlanLabel":"Grok Bot Plan","cursorPlanName":"Premium"
        """), fetchedAt: fetched)

        #expect(reading.snapshot.limits.count == 1)
        let limit = try #require(reading.snapshot.limits.first)
        #expect(limit.kind == .other("grok:weekly"))
        #expect(limit.percent == 12)
        #expect(limit.title == "Grok weekly usage")
        #expect(abs(limit.resetsAt.timeIntervalSince1970 - 1_894_312_800.123) < 0.001)
        #expect(reading.snapshot.fetchedAt == fetched)
        #expect(reading.snapshot.limit(GrokUsageReader.weeklyKind)?.percent == 12)
        #expect(reading.plan?.displayName == "Premium")
    }

    @Test(arguments: [(0.0, 0), (0.4, 0), (99.6, 100), (140.0, 100), (-3.0, 0)])
    func roundsAndClampsThePercent(raw: Double, shown: Int) throws {
        let reading = try GrokUsageReader.decode(response("""
        "usagePercent":\(raw),"nextResetTimestampUtc":"2030-01-10T22:00:00Z"
        """))
        #expect(reading.snapshot.limits[0].percent == shown)
    }

    @Test func readsAResetWithoutFractionalSeconds() throws {
        let reading = try GrokUsageReader.decode(response("""
        "usagePercent":12,"nextResetTimestampUtc":"2030-01-10T22:00:00Z"
        """))
        #expect(reading.snapshot.limits[0].resetsAt == Date(timeIntervalSince1970: 1_894_312_800))
    }

    @Test func aMissingPlanNameLeavesThePlanUnknown() throws {
        let reading = try GrokUsageReader.decode(response("""
        "usagePercent":12,"nextResetTimestampUtc":"2030-01-10T22:00:00Z","cursorPlanName":""
        """))
        #expect(reading.plan == nil)
    }

    /// A missing value is unknown, never 0%: a confident 0% would never warn.
    @Test(arguments: [
        #"{"nextResetTimestampUtc":"2030-01-10T22:00:00Z"}"#,
        #"{"usagePercent":12}"#,
        #"{"usagePercent":12,"nextResetTimestampUtc":"next monday"}"#,
        #"{"usagePercent":"12","nextResetTimestampUtc":"2030-01-10T22:00:00Z"}"#,
        #"{"code":"internal","message":"boom"}"#,
        "not json",
        "",
    ])
    func anUnreadableResponseFailsInsteadOfShowingZero(body: String) {
        #expect(throws: GrokUsageError.invalidResponse) {
            try GrokUsageReader.decode(Data(body.utf8))
        }
    }
}

@Suite struct GrokTokenTests {
    @Test func readsTheTokenCursorSaved() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.makeDatabase(["cursorAuth/refreshToken": "refresh", "cursorAuth/accessToken": "access-1"])
        #expect(try GrokUsageReader.token(inDatabaseAt: folder.database) == AccessToken("access-1"))
    }

    @Test func aMissingDatabaseMeansCursorIsNotInstalled() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        #expect(throws: GrokUsageError.notInstalled) {
            try GrokUsageReader.token(inDatabaseAt: folder.database)
        }
    }

    @Test(arguments: [["cursorAuth/refreshToken": "refresh"], ["cursorAuth/accessToken": ""]])
    func aMissingOrEmptyTokenMeansNotSignedIn(rows: [String: String]) throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.makeDatabase(rows)
        #expect(throws: GrokUsageError.notSignedIn) {
            try GrokUsageReader.token(inDatabaseAt: folder.database)
        }
    }

    @Test func aFileThatIsNotADatabaseIsUnavailable() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try Data("not a database, and long enough to be read as a header".utf8).write(to: folder.database)
        #expect(throws: GrokUsageError.unavailable) {
            try GrokUsageReader.token(inDatabaseAt: folder.database)
        }
    }

    /// Cursor keeps the database in write-ahead mode. A closed Cursor leaves the log empty,
    /// and the read must then create and change nothing beside Cursor's database.
    @Test func readingAClosedDatabaseTouchesNoFiles() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.makeDatabase(["cursorAuth/accessToken": "access-1"], writeAhead: true)
        let before = try folder.files()
        #expect(before.first { $0.name == "state.vscdb-wal" }?.size ?? 0 == 0)
        #expect(try GrokUsageReader.token(inDatabaseAt: folder.database) == AccessToken("access-1"))
        #expect(try folder.files() == before)
    }

    @Test func readingADatabaseWithNoSideFilesCreatesNone() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.makeDatabase(["cursorAuth/accessToken": "access-1"], writeAhead: true)
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: folder.database.path + suffix) }
        #expect(try GrokUsageReader.token(inDatabaseAt: folder.database) == AccessToken("access-1"))
        #expect(try folder.files().map(\.name) == ["state.vscdb"])
    }

    /// While Cursor runs, a token it just refreshed can still be in the write-ahead log only.
    @Test func seesATokenStillInTheWriteAheadLog() throws {
        let folder = try TemporaryFolder()
        defer { folder.remove() }
        try folder.makeDatabase(["cursorAuth/accessToken": "old"], writeAhead: true)
        let cursor = try folder.open()
        defer { sqlite3_close(cursor) }
        try exec(cursor, "UPDATE ItemTable SET value = 'fresh' WHERE key = 'cursorAuth/accessToken'")
        #expect(try folder.files().first { $0.name == "state.vscdb-wal" }?.size ?? 0 > 0)
        #expect(try GrokUsageReader.token(inDatabaseAt: folder.database) == AccessToken("fresh"))
    }
}

@Suite struct GrokRequestTests {
    @Test func asksTheOneReadOnlyEndpointWithTheBearer() throws {
        let request = GrokUsageReader.request(token: AccessToken("access-1"))
        #expect(request.url?.absoluteString == "https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus")
        #expect(request.httpMethod == "POST")
        #expect(request.httpBody == Data("{}".utf8))
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-1")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Connect-Protocol-Version") == "1")
    }

    @Test func mapsTheStatusToAResultWithoutReadingAnErrorBody() throws {
        let body = Data("{}".utf8)
        #expect(try GrokUsageReader.body(status: 200, data: body) == body)
        #expect(throws: GrokUsageError.tokenRejected) { try GrokUsageReader.body(status: 401, data: body) }
        #expect(throws: GrokUsageError.unavailable) { try GrokUsageReader.body(status: 500, data: body) }
        #expect(throws: GrokUsageError.unavailable) { try GrokUsageReader.body(status: 0, data: body) }
    }
}

@Suite struct GrokReadSequenceTests {
    private static let good = response(#""usagePercent":12,"nextResetTimestampUtc":"2030-01-10T22:00:00Z""#)

    /// Hands out `tokens` in order, repeating the last; rejects any token in `rejected`.
    private func reader(tokens: [String], rejected: Set<String>, sent: Sent) -> GrokUsageReader {
        let remaining = Mutex(tokens)
        return GrokUsageReader(
            readToken: { () throws(GrokUsageError) -> AccessToken in
                AccessToken(remaining.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] })
            },
            post: { (token: AccessToken) async throws(GrokUsageError) -> Data in
                sent.record(token.value)
                if rejected.contains(token.value) { throw .tokenRejected }
                return Self.good
            })
    }

    @Test func aGoodTokenIsSentOnce() async throws {
        let sent = Sent()
        let reading = try await reader(tokens: ["a"], rejected: [], sent: sent).read()
        #expect(reading.snapshot.limits[0].percent == 12)
        #expect(sent.tokens == ["a"])
    }

    /// Cursor may have replaced the token since the read: one re-read, one retry.
    @Test func aRejectedTokenIsReReadAndRetriedOnceWhenItChanged() async throws {
        let sent = Sent()
        let reading = try await reader(tokens: ["old", "new"], rejected: ["old"], sent: sent).read()
        #expect(reading.snapshot.limits[0].percent == 12)
        #expect(sent.tokens == ["old", "new"])
    }

    @Test func anUnchangedRejectedTokenIsNotSentAgain() async {
        let sent = Sent()
        await #expect(throws: GrokUsageError.tokenRejected) {
            try await reader(tokens: ["old"], rejected: ["old"], sent: sent).read()
        }
        #expect(sent.tokens == ["old"])
    }

    @Test func aSecondRejectionEndsTheRead() async {
        let sent = Sent()
        await #expect(throws: GrokUsageError.tokenRejected) {
            try await reader(tokens: ["old", "new"], rejected: ["old", "new"], sent: sent).read()
        }
        #expect(sent.tokens == ["old", "new"])
    }

    /// A poll does not resend a token Cursor rejected; a menu open or Refresh does.
    @Test func aPollDoesNotResendARejectedToken() async {
        let sent = Sent()
        let grok = reader(tokens: ["old"], rejected: ["old"], sent: sent)
        await #expect(throws: GrokUsageError.tokenRejected) { try await grok.read() }
        await #expect(throws: GrokUsageError.alreadyRejected) { try await grok.read(poll: true) }
        #expect(sent.tokens == ["old"])
        await #expect(throws: GrokUsageError.tokenRejected) { try await grok.read() }
        #expect(sent.tokens == ["old", "old"])
    }

    @Test func aPollSendsATokenCursorRenewed() async throws {
        let sent = Sent()
        let grok = reader(tokens: ["old", "old", "new"], rejected: ["old"], sent: sent)
        await #expect(throws: GrokUsageError.tokenRejected) { try await grok.read() }
        #expect(try await grok.read(poll: true).snapshot.limits[0].percent == 12)
        #expect(sent.tokens == ["old", "new"])
    }

    @Test func aSignedOutCursorSendsNothing() async {
        let sent = Sent()
        let reader = GrokUsageReader(
            readToken: { () throws(GrokUsageError) -> AccessToken in throw .notSignedIn },
            post: { (token: AccessToken) async throws(GrokUsageError) -> Data in
                sent.record(token.value)
                return Self.good
            })
        await #expect(throws: GrokUsageError.notSignedIn) { try await reader.read() }
        #expect(sent.tokens.isEmpty)
    }
}

/// The tokens a reader sent, in order.
private final class Sent: Sendable {
    private let values = Mutex<[String]>([])
    var tokens: [String] { values.withLock { $0 } }
    func record(_ token: String) { values.withLock { $0.append(token) } }
}

private struct SQLiteFailure: Error {}

private func exec(_ database: OpaquePointer?, _ sql: String) throws {
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw SQLiteFailure() }
}

/// A stand-in for Cursor's globalStorage folder.
private struct TemporaryFolder {
    let url: URL
    var database: URL { url.appendingPathComponent("state.vscdb") }

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("grok-usage-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: url) }

    struct File: Equatable {
        var name: String
        var size: Int
        var modified: Date
    }

    func files() throws -> [File] {
        try FileManager.default.contentsOfDirectory(atPath: url.path).sorted().map { name in
            let attributes = try FileManager.default.attributesOfItem(atPath: url.appendingPathComponent(name).path)
            return File(name: name, size: attributes[.size] as? Int ?? -1,
                        modified: attributes[.modificationDate] as? Date ?? .distantPast)
        }
    }

    func open() throws -> OpaquePointer? {
        var handle: OpaquePointer?
        guard sqlite3_open(database.path, &handle) == SQLITE_OK else { throw SQLiteFailure() }
        return handle
    }

    /// Cursor's table: text keys and values. Closing the last connection folds a write-ahead
    /// log back into the main file and removes the side files, as when Cursor quits.
    func makeDatabase(_ rows: [String: String], writeAhead: Bool = false) throws {
        let handle = try open()
        defer { sqlite3_close(handle) }
        if writeAhead { try exec(handle, "PRAGMA journal_mode = WAL") }
        try exec(handle, "CREATE TABLE ItemTable (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)")
        for (key, value) in rows {
            try exec(handle, "INSERT INTO ItemTable VALUES ('\(key)', '\(value)')")
        }
    }
}
