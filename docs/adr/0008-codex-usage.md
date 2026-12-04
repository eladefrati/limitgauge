---
title: "ADR-0008: Read Codex limits through its local app server"
status: Accepted
date: 2026-12-04
---

# ADR-0008: Codex usage through its own sign-in

**Status:** Accepted

## Context

The menu should show Codex subscription limits beside Claude's, without another login, a
pasted token or an estimate from token counts. The Codex CLI reports the account's limits
through the `account/rateLimits/read` method of its app server, which the CLI marks
experimental.

## Decision

1. **Off by default.** A Settings switch turns Codex on; until then limitgauge never starts
   Codex.
2. **One short-lived helper per fetch.** limitgauge starts `codex app-server --stdio`,
   completes the `initialize` / `initialized` handshake and calls `account/rateLimits/read`.
   It never starts a thread or a turn, logs in or out, or redeems credits, and never reads or
   stores Codex's credentials. The executable is looked up in the usual install locations and
   then on the app's `PATH`, never through a shell.
3. **Codex owns its sign-in.** The helper may refresh it or write its own state. ADR-0001's
   never-refresh rule covers Claude only.
4. **Only what Codex returns.** Each returned window is a limit, titled with its bucket and
   duration. A missing window is not 0%. A window without a duration or a reset time is left
   out. A malformed value fails the read, and the last snapshot stays with its age.
5. **The same service as Claude.** Codex reuses the cache, the headroom pacing (ADR-0002),
   the backoff and the warnings (ADR-0005), with its own saved state under the `codex`
   namespace. One threshold applies to every Codex window. A warning's identity is the
   bucket and the window's duration.
6. **Bounded.** The helper gets 15 seconds and 1 MiB of output, and is terminated and reaped
   before the read returns. Its responses, its standard error and account identifiers are
   never logged or stored.

## Consequences

- A due Codex fetch costs a process launch. The two-minute cache and the headroom pacing
  bound how often.
- Codex missing, signed out or changed shows a message in its own section; Claude is never
  affected. A protocol change shows as an unreadable response, not a wrong number.
