---
title: "ADR-0008: Read Grok limits with Cursor's existing sign-in"
status: Implemented locally; human acceptance pending
date: 2026-12-03
---

# ADR-0008: Grok usage through Cursor's sign-in

## Context

Grok Bot and `grok-build` are made by Cursor's maker and bill through the Cursor account. The
Grok Bot app's Usage & billing page shows one weekly percentage with a reset time and a plan
name. The same menu should show that number without another login, a pasted token, or a
Keychain dialog.

Goal: a Grok section equal to the Codex one (plan, weekly bar, reset, warning, color, compact
bar). Not in scope: credits, the per-feature "Grok Bot usage" breakdown, banked resets,
enterprise pooled allowances. Must never happen: a Keychain dialog, a token refresh or any
write to Cursor's or Grok Bot's files, or a logged token, response body or account ID.

## Approaches

- **A. Cursor's saved sign-in (chosen).** Cursor keeps its access token unencrypted in its
  local settings database. Read it, make the one usage request the Grok app makes. No dialog,
  no new login. Undocumented, and needs Cursor signed in to the same account.
- **B. Grok Bot's own sign-in.** Stored encrypted under a Keychain key, so reading it raises
  the dialog ADR-0004 exists to avoid. Rejected.
- **C. A command-line tool.** Neither `cursor-agent` nor `grok-build` reports usage. Not
  possible today.

## Decision

1. Read `cursorAuth/accessToken` from
   `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`, opened read-only
   with the system SQLite library. No new dependency, no subprocess. The database is in
   write-ahead mode. When the log beside it is empty or absent, the main file is complete and
   is read as immutable, which creates and changes no file. Only when the log holds changes
   does the read join as an ordinary read-only connection, so a token Cursor has just
   renewed is seen.
2. POST an empty JSON body to
   `https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus` with the token as
   a bearer and `Connect-Protocol-Version: 1`, on the same ephemeral, cache-free session
   settings the Claude client uses. This is the only host and the only endpoint.
3. Never refresh the token. Cursor owns it. On 401, re-read once and retry once if the token
   changed (the ADR-0001 sequence); otherwise show "Open Cursor to refresh its sign-in."
4. Map `usagePercent` (rounded, clamped to 0...100) and `nextResetTimestampUtc` to one limit
   with the stable identity `grok:weekly` and the title "Grok weekly usage", so a
   notification names its provider. The plan row shows
   `cursorPlanName`. A missing percent or reset fails the read and keeps the last good
   snapshot; it is never shown as 0%.
5. Reuse UsageService, its cache, pacing, backoff and warning delivery, as ADR-0007 did, with
   its own storage namespace `grok`, its own poller, one warning threshold (default 80) and
   one bar color (default blue). The compact view gains a fourth bar, "Grok". The red dot
   reflects any of the three providers.
6. Errors are per provider and plain: Cursor not installed, not signed in, sign-in rejected,
   unreachable, unreadable response. A missing Cursor never disturbs Claude or Codex.

## Consequences

- Nothing to configure for someone already signed in to Cursor. Someone who uses Grok Bot
  without Cursor gets a clear "sign in to Cursor" message rather than usage.
- The endpoint and the token's location are private to Cursor and can change without notice.
  Failures are visible and stale readings keep their timestamps.
- The README gains a Grok paragraph and the "not affiliated" line names Cursor and xAI.

## Verification

A live read on 2026-12-03 with Cursor 3.32.24 and Grok Bot 1.4.0 returned HTTP 200 with a
weekly percentage, reset time and plan name matching the Grok Bot settings page. No raw
response was saved.

Synthetic decoder, token-reader, request and retry-sequence tests cover the reader, including
that reading a closed database leaves every file beside it unchanged. Service tests cover the
separate cache, backoff and warning identity. `make test` passed 163 tests across 28 suites.
The signed release bundle ran locally with Cursor closed and stored a fresh Grok reading and
plan; the timestamps of Cursor's side files did not change. The rendered menu and Settings
window were not inspected, so human visual acceptance remains pending. The installed
Applications copy was not replaced.
