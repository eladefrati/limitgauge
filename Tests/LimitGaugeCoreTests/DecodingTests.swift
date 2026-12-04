import Foundation
import Testing
@testable import LimitGaugeCore

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int, _ s: Double = 0) -> Date {
    var c = DateComponents()
    (c.year, c.month, c.day, c.hour, c.minute) = (y, mo, d, h, mi)
    c.second = Int(s)
    c.nanosecond = Int((s - Double(Int(s))) * 1_000_000_000)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal.date(from: c)!
}

@Suite struct UsageDecodingTests {
    @Test func fullResponseDecodesEveryRow() throws {
        let now = Date()
        let snap = try UsageDecoding.snapshot(from: fixture("usage"), fetchedAt: now)

        #expect(snap.fetchedAt == now)
        #expect(snap.limits.count == 2)

        let week = try #require(snap.limit(.weeklyAll))
        #expect(week.percent == 50)
        #expect(abs(week.resetsAt.timeIntervalSince(utc(2030, 1, 10, 22, 0, 0.123))) < 0.001)
        #expect(week.scopeName == nil)
        #expect(week.title == "This week")

        let scoped = try #require(snap.limit(.weeklyScoped))
        #expect(scoped.percent == 75)
        #expect(scoped.scopeName == "Fable")
        #expect(scoped.title == "Fable this week")

        let cloud = try #require(snap.cloudCredits)
        #expect(cloud.limitDollars == 100)
        #expect(cloud.remainingDollars == 100)
        #expect(cloud.resetsAt == utc(2030, 2, 1, 8, 0))

        let credits = try #require(snap.usageCredits)
        #expect(credits.used == 0)
        #expect(credits.currency == "USD")
        #expect(credits.balance == nil)

        let resets = try #require(snap.limitResets)
        #expect(resets.grants.isEmpty)
        #expect(resets.ineligibleReason == nil)

        let breakdown = try #require(snap.weeklyBreakdown)
        #expect(breakdown == [
            BreakdownRow(name: "Claude Code", percent: 70),
            BreakdownRow(name: "Chats", percent: 20),
            BreakdownRow(name: "Cowork", percent: 10),
            BreakdownRow(name: "Other", percent: 0),
        ])
    }

    @Test func limitsOnlyResponseLeavesOptionalRowsNil() throws {
        let snap = try UsageDecoding.snapshot(from: fixture("usage-limits-only"))
        #expect(snap.limits.count == 2)
        #expect(snap.cloudCredits == nil)
        #expect(snap.usageCredits == nil)
        #expect(snap.limitResets == nil)
        #expect(snap.weeklyBreakdown == nil)
    }

    @Test func renamedCodenameKeyHidesOnlyItsRow() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: fixture("usage")) as? [String: Any])
        json["iguana_necktie"] = "gone"
        json["seven_day_breakdown"] = ["rows": "not an array"]
        let data = try JSONSerialization.data(withJSONObject: json)

        let snap = try UsageDecoding.snapshot(from: data)
        #expect(snap.limits.count == 2)
        #expect(snap.cloudCredits == nil)
        #expect(snap.weeklyBreakdown == nil)
        #expect(snap.usageCredits != nil)
    }

    @Test func missingLimitsIsAnError() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: fixture("usage")) as? [String: Any])
        json["limits"] = nil
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: UsageDecoding.Error.missingLimits) {
            try UsageDecoding.snapshot(from: data)
        }
    }

    /// A fractional percent in one element drops that element, not the fetch (ADR-0001, Consequences).
    @Test func oneMalformedLimitIsDropped() throws {
        let data = Data("""
        {"limits": [{"kind": "monthly_thing", "percent": 12.5, "resets_at": "2030-01-07T05:00:00+00:00"},
                    {"kind": "weekly_all", "percent": 50, "resets_at": "2030-01-10T22:00:00+00:00"},
                    {"kind": "weekly_scoped", "percent": 75, "resets_at": "2030-01-10T22:00:00+00:00",
                     "scope": {"model": {"display_name": 7}}}]}
        """.utf8)
        let snap = try UsageDecoding.snapshot(from: data)
        #expect(snap.limits.map(\.kind) == [.weeklyAll])
        #expect(snap.unreadableLimitKinds == ["monthly_thing", "weekly_scoped"])
    }

    /// The session limit is not tracked: its element is skipped whether it reads or not, so
    /// it is never shown, never warned about and never reported as unreadable.
    @Test func sessionLimitIsNotKept() throws {
        let snap = try UsageDecoding.snapshot(from: fixture("usage"))
        #expect(snap.limits.map(\.kind) == [.weeklyAll, .weeklyScoped])
        #expect(snap.unreadableLimitKinds == nil)
    }

    @Test func unreadableSessionIsNotReported() throws {
        let data = Data("""
        {"limits": [{"kind": "session", "percent": 12.5, "resets_at": "2030-01-07T05:00:00+00:00"},
                    {"kind": "weekly_all", "percent": 50, "resets_at": "2030-01-10T22:00:00+00:00"}]}
        """.utf8)
        let snap = try UsageDecoding.snapshot(from: data)
        #expect(snap.limits.map(\.kind) == [.weeklyAll])
        #expect(snap.unreadableLimitKinds == nil)
    }

    /// Nothing tracked came back, and nothing was unreadable: an empty reading, not a failure.
    @Test func sessionOnlyResponseHasNoLimits() throws {
        let data = Data("""
        {"limits": [{"kind": "session", "percent": 12, "resets_at": "2030-01-07T05:00:00+00:00"}]}
        """.utf8)
        #expect(try UsageDecoding.snapshot(from: data).limits.isEmpty)
    }

    @Test func aSkippedSessionDoesNotExcuseUnreadableLimits() {
        let data = Data("""
        {"limits": [{"kind": "session", "percent": 12, "resets_at": "2030-01-07T05:00:00+00:00"},
                    {"kind": "weekly_all", "percent": 50.5, "resets_at": "2030-01-10T22:00:00+00:00"}]}
        """.utf8)
        #expect(throws: UsageDecoding.Error.missingLimits) {
            try UsageDecoding.snapshot(from: data)
        }
    }

    /// The log line names each failing field and how it failed, never its value.
    @Test func unreadableElementsNameTheirFailingFields() throws {
        let data = Data("""
        [{"kind": "session", "percent": 0, "resets_at": null},
         {"kind": "session", "percent": 0},
         {"kind": "session", "percent": 12.5, "resets_at": "2030-01-07T05:00:00+00:00"},
         {"kind": "session", "percent": 1, "resets_at": "tomorrow"},
         {"kind": "weekly_scoped", "percent": 75, "resets_at": "2030-01-10T22:00:00+00:00",
          "scope": {"model": {"display_name": 7}}},
         {"percent": 1, "resets_at": "2030-01-10T22:00:00+00:00"},
         "session",
         {"kind": "weekly_all", "percent": 50, "resets_at": "2030-01-10T22:00:00+00:00", "scope": null}]
        """.utf8)
        let elements = try JSONDecoder().decode([LenientRawLimit].self, from: data)
        #expect(elements.map(\.logDescription) == [
            "session (resets_at: null)",
            "session (resets_at: missing)",
            "session (percent: not an integer)",
            "session (resets_at: not a date)",
            "weekly_scoped (scope: not the known shape)",
            "(no kind) (kind: missing)",
            "(no kind) (not an object)",
            "weekly_all",
        ])
    }

    @Test func incompleteElementsAreCounted() throws {
        let data = Data("""
        {"limits": [{"kind": "weekly_scoped", "percent": 12},
                    {"kind": 3, "percent": 1, "resets_at": "2030-01-10T22:00:00+00:00"},
                    {"kind": "weekly_all", "percent": 50, "resets_at": "2030-01-10T22:00:00+00:00"}]}
        """.utf8)
        let snap = try UsageDecoding.snapshot(from: data)
        #expect(snap.unreadableLimitKinds == ["weekly_scoped", ""])
    }

    @Test func withheldResetsKeepTheirReason() throws {
        let data = Data("""
        {"limits": [{"kind": "session", "percent": 1, "resets_at": "2030-01-07T05:00:00+00:00"}],
         "cedar_ember": {"eligible": false, "ineligible_reason": "surface", "grants": []}}
        """.utf8)
        let resets = try #require(try UsageDecoding.snapshot(from: data).limitResets)
        #expect(resets.ineligibleReason == "surface")
        #expect(resets.grants.isEmpty)
    }

    @Test func snapshotSavedBeforeStillDecodes() throws {
        let saved = Data(#"{"limits": [], "fetchedAt": 0}"#.utf8)
        #expect(try JSONDecoder().decode(UsageSnapshot.self, from: saved).unreadableLimitKinds == nil)
    }

    @Test func limitsThatIsNotAnArrayIsMissing() {
        let data = Data(#"{"limits": {"kind": "session"}}"#.utf8)
        #expect(throws: UsageDecoding.Error.missingLimits) {
            try UsageDecoding.snapshot(from: data)
        }
    }

    @Test func unknownLimitKindIsKept() throws {
        let data = Data("""
        {"limits": [{"kind": "monthly_thing", "percent": 5, "resets_at": "2026-11-01T00:00:00+00:00"}]}
        """.utf8)
        let snap = try UsageDecoding.snapshot(from: data)
        #expect(snap.limits.first?.kind == .other("monthly_thing"))
        #expect(snap.limits.first?.title == "monthly_thing")
    }

    @Test func moneyUsesExponent() throws {
        let data = Data("""
        {"limits": [{"kind": "session", "percent": 1, "resets_at": "2026-11-01T00:00:00+00:00"}],
         "spend": {"used": {"amount_minor": 1234, "currency": "USD", "exponent": 2},
                   "balance": {"amount_minor": 5000, "currency": "USD", "exponent": 2}}}
        """.utf8)
        let credits = try #require(try UsageDecoding.snapshot(from: data).usageCredits)
        #expect(credits.used == Decimal(string: "12.34"))
        #expect(credits.balance == 50)
    }

    @Test func profileDecodesToPlan() throws {
        let plan = try UsageDecoding.plan(from: fixture("profile"))
        #expect(plan.rateLimitTier == "default_claude_max_5x")
        #expect(plan.displayName == "Max 5x")
    }

    @Test func planDisplayNames() {
        #expect(Plan(rateLimitTier: "default_claude_max_20x").displayName == "Max 20x")
        #expect(Plan(rateLimitTier: "default_claude_pro").displayName == "Pro")
        #expect(Plan(rateLimitTier: "something_else").displayName == "Something Else")
    }
}

@Suite struct DateParsingTests {
    @Test func sixFractionalDigits() {
        let d = ISO8601.date("2026-10-18T07:10:00.471323+00:00")
        #expect(d != nil)
        #expect(abs(d!.timeIntervalSince(utc(2026, 10, 18, 7, 10, 0.471))) < 0.001)
    }

    @Test func noFraction() {
        #expect(ISO8601.date("2026-11-05T07:59:00+00:00") == utc(2026, 11, 5, 7, 59))
    }

    @Test func zuluAndOneDigit() {
        #expect(ISO8601.date("2026-11-05T07:59:00Z") == utc(2026, 11, 5, 7, 59))
        #expect(abs(ISO8601.date("2026-11-05T07:59:00.5Z")!.timeIntervalSince(utc(2026, 11, 5, 7, 59, 0.5))) < 0.001)
    }

    @Test func garbageIsNil() {
        #expect(ISO8601.date("yesterday") == nil)
    }
}

@Suite struct CredentialParsingTests {
    @Test func parsesClaudeCodeItem() throws {
        let data = Data("""
        {"claudeAiOauth": {"accessToken": "sk-ant-oat01-test", "refreshToken": "r", "expiresAt": 4102444800241,
                           "scopes": ["user:inference"], "subscriptionType": "max"}}
        """.utf8)
        let token = try ClaudeCodeCredentials.parse(data)
        #expect(token.value == "sk-ant-oat01-test")
    }

    @Test func tokenNeverPrints() throws {
        let token = try ClaudeCodeCredentials.parse(Data(#"{"claudeAiOauth": {"accessToken": "sk-ant-oat01-secret"}}"#.utf8))
        var dumped = ""
        dump(token, to: &dumped)
        for text in ["\(token)", String(reflecting: token), dumped] {
            #expect(!text.contains("secret"))
        }
    }

    @Test func securityExitCodesMapToErrors() {
        #expect(ClaudeCodeCredentials.error(forExitCode: 0) == nil)
        #expect(ClaudeCodeCredentials.error(forExitCode: 44) == .notFound)
        #expect(ClaudeCodeCredentials.error(forExitCode: 36) == .refused(exitCode: 36))
        #expect(ClaudeCodeCredentials.error(forExitCode: 51) == .refused(exitCode: 51))
        #expect(ClaudeCodeCredentials.error(forExitCode: 128) == .refused(exitCode: 128))
        #expect(ClaudeCodeCredentials.error(forExitCode: 1) == .failed(exitCode: 1))
    }

    @Test func missingTokenIsMalformed() {
        let data = Data(#"{"claudeAiOauth": {"refreshToken": "r"}}"#.utf8)
        #expect(throws: CredentialError.malformed) {
            try ClaudeCodeCredentials.parse(data)
        }
    }

    /// The item's expiresAt is not read: the endpoint decides expiry (ADR-0004 point 1).
    @Test func expiryIsNotTheReadersBusiness() throws {
        let data = Data(#"{"claudeAiOauth": {"accessToken": "t", "expiresAt": 1000}}"#.utf8)
        #expect(try ClaudeCodeCredentials.parse(data).value == "t")
    }
}
