---
title: "ADR-0009: Read Grok limits with Cursor's existing sign-in"
status: Accepted
date: 2026-12-04
---

# ADR-0009: Grok usage through Cursor's sign-in

**Status:** Accepted

## Context

Grok Bot usage is metered on the user's Cursor account. The Grok Bot app's Usage & billing
page shows one weekly percentage, its reset time and a plan name. The menu should show that
number without another login, a pasted token or a Keychain dialog.

Three ways to read it:

- **Cursor's saved sign-in.** Cursor keeps its access token unencrypted in its local
  settings database. No dialog, no new login; undocumented, and Cursor must be signed in to
  the same account.
- **Grok Bot's own sign-in.** Kept encrypted under a Keychain key, so reading it raises the
  dialog ADR-0004 exists to avoid.
- **A command-line tool.** Grok Build shows the allowance only in its interactive `/usage`
  window; no command prints it for a script.

## Decision

1. **Off by default.** A Settings switch turns Grok on; until then limitgauge never opens
   Cursor's database.
2. **Read Cursor's token, read-only.** `cursorAuth/accessToken` from
   `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`, through the system
   SQLite library. The database is in write-ahead mode: with the log empty or absent the main
   file is opened as immutable, which creates and changes no file; with changes in the log it
   is opened as an ordinary read-only connection, so a token Cursor has just renewed is seen.
3. **One request.** POST `{}` to
   `https://api2.cursor.sh/aiserver.v1.DashboardService/GetSandUsageStatus` with the token as
   a bearer and `Connect-Protocol-Version: 1`. Only `usagePercent`, `nextResetTimestampUtc`
   and `cursorPlanName` are decoded; an error body is never read.
4. **Never refresh.** Cursor owns the token. On 401, re-read once and retry once if it
   changed (ADR-0001). A poll does not resend a token Cursor rejected (ADR-0002 point 3); the
   menu asks the user to open Cursor, which renews it.
5. **The same service as Claude.** One limit with the identity `grok:weekly`, rounded and
   clamped to 0 to 100, its own saved state under the `grok` namespace and one warning
   threshold. A missing percent or reset fails the read; it is never shown as 0%.

## Consequences

- The endpoint and the token's location are private to Cursor and can change without notice;
  a change shows as an error and the last reading with its age.
- Someone who uses Grok Bot without Cursor on this Mac gets a "sign in to Cursor" message.
