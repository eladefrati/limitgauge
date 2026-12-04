---
title: "ADR-0007: Drop the session limit"
status: Accepted
date: 2026-12-04
---

# ADR-0007: Drop the session limit

**Status:** Accepted

## Context

Anthropic is phasing out the five-hour session limit. Accounts moved off it get no `session`
element from the usage endpoint, even while Claude is in use, so the **Current session** row
sat at 0% for good, read as idle, and never warned.

## Decision

1. A `limits[]` element of kind `session` is skipped when a response is decoded, whether it
   reads or not: it is never shown, never warned about and never reported as unreadable.
2. The **Current session** row, its idle and unreadable variants, and its warning threshold
   are removed. A response holding only a session limit decodes to an empty set of limits,
   not an error.

## Consequences

- An account that still has a five-hour window sees no session row and gets no session
  warning from limitgauge.
- A snapshot cached before the change that holds a session limit no longer decodes; the menu
  is empty at the first launch until the launch fetch lands.
