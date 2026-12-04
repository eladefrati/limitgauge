import Foundation
import Synchronization
import Testing
@testable import LimitGaugeCore

private let grokTime = Date(timeIntervalSince1970: 1_800_000_000)

@MainActor
@Suite struct GrokServiceTests {
    private func reading(percent: Int = 20) -> ProviderReading {
        ProviderReading(snapshot: UsageSnapshot(limits: [
            RateLimit(kind: GrokUsageReader.weeklyKind, percent: percent,
                      resetsAt: grokTime.addingTimeInterval(5 * 86_400), displayTitle: "Grok weekly usage")
        ], fetchedAt: grokTime), plan: Plan(rateLimitTier: "Premium"))
    }

    @Test func grokKeepsItsOwnReadingsBesideClaudeAndCodex() async {
        let fixture = StoreFixture()
        defer { fixture.clean() }
        let codex = SnapshotStore(defaults: fixture.defaults, namespace: "codex")
        let other = UsageSnapshot(limits: [], fetchedAt: grokTime.addingTimeInterval(-60))
        codex.save(snapshot: other)
        let store = SnapshotStore(defaults: fixture.defaults, namespace: "grok")
        let value = reading()
        let service = UsageService(readGrok: { _ in value }, store: store, delivery: RecordingDelivery(),
                                   thresholds: { .default }, now: { grokTime })
        #expect(await service.refresh(.launch).value == .fetched)
        #expect(service.snapshot == value.snapshot)
        #expect(service.plan?.displayName == "Premium")
        #expect(store.loadSnapshot() == value.snapshot)
        #expect(codex.loadSnapshot() == other)
        #expect(fixture.defaults.data(forKey: "grok.snapshot") != nil)
    }

    @Test func aRejectedSignInKeepsTheLastReadingAndWaitsForTheUser() async {
        let fixture = StoreFixture()
        defer { fixture.clean() }
        let store = SnapshotStore(defaults: fixture.defaults, namespace: "grok")
        let old = reading(percent: 40).snapshot
        store.save(snapshot: old)
        let service = UsageService(readGrok: { (_: Bool) async throws(GrokUsageError) -> ProviderReading in
            throw .tokenRejected
        }, store: store, delivery: RecordingDelivery(), thresholds: { .default }, now: { grokTime })
        #expect(await service.refresh(.refreshRow).value == .failed(.grok(.tokenRejected)))
        #expect(service.problem?.message == "Open Cursor to refresh its sign-in, then refresh.")
        #expect(service.snapshot == old)
        #expect(service.nextPoll == grokTime.addingTimeInterval(3600))
    }

    /// A poll that declined to resend a rejected token sent nothing, so the next menu open
    /// reads again (ADR-0002 point 1).
    @Test func aPollThatSentNothingLetsTheMenuReadAgain() async {
        let fixture = StoreFixture()
        defer { fixture.clean() }
        let menuReads = Mutex(0)
        let service = UsageService(readGrok: { (poll: Bool) async throws(GrokUsageError) -> ProviderReading in
            if poll { throw .alreadyRejected }
            menuReads.withLock { $0 += 1 }
            throw .tokenRejected
        }, store: SnapshotStore(defaults: fixture.defaults, namespace: "grok"),
           delivery: RecordingDelivery(), thresholds: { .default }, now: { grokTime })
        #expect(await service.refresh(.poll).value == .failed(.grok(.tokenRejected)))
        #expect(await service.refresh(.menuOpen).value == .failed(.grok(.tokenRejected)))
        #expect(menuReads.withLock { $0 } == 1)
    }

    @Test func anUnreachableServiceBacksOffLikeAnyTransientFailure() async {
        let fixture = StoreFixture()
        defer { fixture.clean() }
        let service = UsageService(readGrok: { (_: Bool) async throws(GrokUsageError) -> ProviderReading in
            throw .unavailable
        }, store: SnapshotStore(defaults: fixture.defaults, namespace: "grok"),
           delivery: RecordingDelivery(), thresholds: { .default }, now: { grokTime })
        #expect(await service.refresh(.refreshRow).value == .failed(.grok(.unavailable)))
        #expect(service.snapshot == nil)
        #expect(service.nextPoll == grokTime.addingTimeInterval(600))
    }

    @Test func aWarningIsNamedForGrokAndPostedOncePerWeek() async {
        let fixture = StoreFixture()
        defer { fixture.clean() }
        let store = SnapshotStore(defaults: fixture.defaults, namespace: "grok")
        let value = reading(percent: 90)
        let delivery = RecordingDelivery()
        let service = UsageService(readGrok: { _ in value }, store: store, delivery: delivery,
                                   thresholds: { .default }, now: { grokTime })
        _ = await service.refresh(.launch).value
        _ = await service.refresh(.refreshRow).value
        #expect(delivery.offered.map(\.title) == ["Grok weekly usage"])
        #expect(delivery.identifiers.count == 1)
        #expect(delivery.identifiers[0].hasPrefix("grok:weekly"))
    }

    @Test func everyGrokProblemTellsTheUserWhatToDo() {
        #expect(UsageProblem.grok(.notInstalled).message == "Install Cursor and sign in to see Grok usage.")
        #expect(UsageProblem.grok(.notSignedIn).message == "Sign in to Cursor to see Grok usage.")
        #expect(UsageProblem.grok(.unavailable).message == "Could not reach Cursor for Grok usage.")
        #expect(UsageProblem.grok(.invalidResponse).message == "Grok usage response could not be read.")
    }
}
