import Foundation
import SQLite3
import Synchronization

/// Failures that are safe to show without revealing a token or a response.
public enum GrokUsageError: Error, Equatable, Sendable {
    /// Cursor's settings database is not on this Mac.
    case notInstalled
    /// The database holds no access token.
    case notSignedIn
    /// 401, and Cursor still holds the same token, or a re-read token was rejected too.
    case tokenRejected
    /// A poll found the token Cursor already rejected and sent nothing (ADR-0002 point 3).
    case alreadyRejected
    /// The database could not be read, or the endpoint could not be reached or refused.
    case unavailable
    case invalidResponse
}

/// Reads the weekly Grok limit that the Grok Bot app shows on its Usage & billing page.
/// Grok Bot bills through the Cursor account, so the reading comes from Cursor's service with
/// the access token Cursor already keeps. Read-only by design: it never refreshes the token
/// and never writes to Cursor's or Grok Bot's files (ADR-0009).
public final class GrokUsageReader: Sendable {
    /// The one Grok limit. A stable identity for its warning.
    public static let weeklyKind = RateLimit.Kind.other("grok:weekly")

    static let usageURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus")!
    static let database = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
    static let tokenKey = "cursorAuth/accessToken"

    let readToken: @Sendable () throws(GrokUsageError) -> AccessToken
    let post: @Sendable (AccessToken) async throws(GrokUsageError) -> Data
    /// The token Cursor rejected after the one re-read. A poll does not send it again.
    private let rejected = Mutex<AccessToken?>(nil)

    /// The production reader: Cursor's own database and Cursor's own endpoint. Neither can be
    /// changed from outside Core. Keep one for the app's lifetime, so a rejected token is
    /// remembered between polls.
    public convenience init() {
        let session = UsageAPI.makeSession()
        self.init(
            readToken: { () throws(GrokUsageError) -> AccessToken in
                try Self.token(inDatabaseAt: Self.database)
            },
            post: { (token: AccessToken) async throws(GrokUsageError) -> Data in
                let data: Data
                let response: URLResponse
                do {
                    (data, response) = try await session.data(for: Self.request(token: token))
                } catch {
                    throw .unavailable
                }
                return try Self.body(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
            })
    }

    init(readToken: @escaping @Sendable () throws(GrokUsageError) -> AccessToken,
         post: @escaping @Sendable (AccessToken) async throws(GrokUsageError) -> Data) {
        self.readToken = readToken
        self.post = post
    }

    /// Cursor may have replaced the token since the read: on a rejection, one re-read and, if
    /// the token changed, one retry. The same sequence as ADR-0001. A poll that reads the token
    /// Cursor already rejected sends nothing (ADR-0002 point 3).
    public func read(poll: Bool = false) async throws(GrokUsageError) -> ProviderReading {
        let token = try readToken()
        if poll, rejected.withLock({ $0 }) == token { throw .alreadyRejected }
        do throws(GrokUsageError) {
            return try await send(token)
        } catch .tokenRejected {
            let fresh = try readToken()
            guard fresh != token else { throw .tokenRejected }
            return try await send(fresh)
        } catch {
            throw error
        }
    }

    /// One request. A rejected token is remembered; an accepted one clears it.
    private func send(_ token: AccessToken) async throws(GrokUsageError) -> ProviderReading {
        do throws(GrokUsageError) {
            let data = try await post(token)
            rejected.withLock { $0 = nil }
            return try Self.decode(data)
        } catch .tokenRejected {
            rejected.withLock { $0 = token }
            throw .tokenRejected
        } catch {
            throw error
        }
    }

    /// Cursor keeps the token as text in the key-value table of its settings database, which
    /// is in write-ahead mode. While the log beside the database holds changes, it can hold a
    /// token newer than the main file, so the read joins as an ordinary read-only connection.
    /// An empty or absent log (Cursor closed, or everything folded back) means the main file
    /// is complete; an ordinary connection would still create or rewrite the side files, so
    /// `immutable` reads the main file alone and touches nothing.
    static func token(inDatabaseAt url: URL) throws(GrokUsageError) -> AccessToken {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { throw .notInstalled }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let logSize = (try? manager.attributesOfItem(atPath: url.path + "-wal")[.size] as? Int) ?? 0
        components?.queryItems = [logSize > 0 ? URLQueryItem(name: "mode", value: "ro")
                                              : URLQueryItem(name: "immutable", value: "1")]
        guard let uri = components?.string else { throw .unavailable }

        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            throw .unavailable
        }
        sqlite3_busy_timeout(handle, 1000)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(handle, "SELECT value FROM ItemTable WHERE key = '\(tokenKey)'", -1, &statement, nil) == SQLITE_OK else {
            throw .unavailable
        }
        switch sqlite3_step(statement) {
        case SQLITE_ROW:
            guard let text = sqlite3_column_text(statement, 0) else { throw .notSignedIn }
            let token = String(cString: text)
            guard !token.isEmpty else { throw .notSignedIn }
            return AccessToken(token)
        case SQLITE_DONE:
            throw .notSignedIn
        default:
            throw .unavailable
        }
    }

    /// A Connect unary call with a JSON body. The request message has no fields.
    static func request(token: AccessToken) -> URLRequest {
        var request = URLRequest(url: usageURL)
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer \(token.value)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.timeoutInterval = 15
        return request
    }

    /// An error body is never read: it can name the account.
    static func body(status: Int, data: Data) throws(GrokUsageError) -> Data {
        switch status {
        case 200..<300: return data
        case 401: throw .tokenRejected
        default: throw .unavailable
        }
    }

    /// Internal to make the response contract directly testable without the network. Only
    /// the three displayed fields are decoded; the rest of the response is discarded.
    static func decode(_ data: Data, fetchedAt: Date = Date()) throws(GrokUsageError) -> ProviderReading {
        guard let response = try? JSONDecoder().decode(UsageStatus.self, from: data),
              let percent = response.usagePercent, percent.isFinite,
              let resetsAt = response.nextResetTimestampUtc.flatMap(Self.date)
        else { throw .invalidResponse }
        let limit = RateLimit(kind: weeklyKind, percent: Int(min(max(percent, 0), 100).rounded()),
                              resetsAt: resetsAt, displayTitle: "Grok weekly usage")
        let plan = response.cursorPlanName.flatMap { $0.isEmpty ? nil : Plan(rateLimitTier: $0) }
        return ProviderReading(snapshot: UsageSnapshot(limits: [limit], fetchedAt: fetchedAt), plan: plan)
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }
}

private struct UsageStatus: Decodable {
    let usagePercent: Double?
    let nextResetTimestampUtc: String?
    let cursorPlanName: String?
}
