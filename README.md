# limitgauge

<p align="center">
	<img src="docs/images/menu-collapsed.png" width="324" alt="The limitgauge menu as it opens: the Claude heading with its plan and a chevron, this week and Fable this week with reset times, then the Updated line, Refresh, Settings, and Quit.">
</p>

limitgauge shows your Claude plan's usage limits in the macOS menu bar. Click the icon to see
this week and the weekly model limit, each with its reset time. The menu also shows your
credits and how the week splits across Claude Code, chats, and Cowork. These are the same
numbers as the Usage page in claude.ai settings.

It can also show your Codex limits and your weekly Grok Bot limit. Both are off until you turn
them on in Settings.

When a limit passes a threshold you set, limitgauge sends a notification and puts a red dot on
its icon. It reads the sign-in that Claude Code already keeps in your Keychain, so you have
nothing to configure and no token to paste.

limitgauge is unofficial and not affiliated with Anthropic.

## Why limitgauge

limitgauge never raises a Keychain dialog, never refreshes or rewrites Claude Code's sign-in,
and calls only two read-only endpoints on `api.anthropic.com`. With Grok on, it calls one
endpoint on Cursor's server ([Codex and Grok](#codex-and-grok)). In the background, it checks
hourly while your limits are far from their thresholds and every 10 minutes when one gets close.

## Requirements

- macOS 26 or later.
- Xcode 26, or its command line tools.
- Claude Code, signed in with your Claude subscription on this Mac.
- To show Codex: the Codex CLI, signed in.
- To show Grok: Cursor, signed in.

## Install

limitgauge has no prebuilt download. Build it from source:

	git clone https://github.com/eladefrati/limitgauge.git
	cd limitgauge
	make install

`make install` builds the app, signs it, and copies it to `/Applications`. Open **limitgauge**
from Applications. It runs in the menu bar and has no Dock icon. On first launch, macOS asks
whether limitgauge can send notifications.

`make install` doesn't restart a running limitgauge. After an upgrade, quit it from its menu
and open it again.

If your keychain has an Apple Development certificate, `make install` signs with the first
one it finds. To use a different one, run `make install SIGN_IDENTITY="<certificate name>"`.
Without a certificate, `make install` signs the build ad hoc, and macOS can reset the
notification permission and **Launch at login** each time you rebuild.

limitgauge raises no Keychain dialog. If macOS asks for access to the "Claude
Code-credentials" item, choose **Deny**. limitgauge doesn't need that access. The dialog means
something outside limitgauge changed, most likely how Claude Code stores the item
([ADR-0004](docs/adr/0004-read-credentials-through-security-cli.md)).

## Read your limits

<p align="center">
	<img src="docs/images/menu.png" width="324" alt="The limitgauge menu with the Claude section opened: its plan, this week and Fable this week with reset times, usage credits, and the week's usage by product, then the Updated line, Refresh, Settings, and Quit.">
</p>

- Click the icon. The menu has a section for each provider that is on, headed by its name and
  plan, with each weekly limit's percent and reset time.
- Click a heading with a chevron to see the rest: for Claude, your credits and the week's usage
  by product; for Codex, its windows shorter than a week. Each section stays open or closed
  until you click it again or quit limitgauge.
- limitgauge fetches new numbers when you open the menu, if the last fetch is more than two
  minutes old. **Refresh** fetches at once.
- A red dot on the icon means a limit is past its warning threshold.
- To open and close the menu from any app, set a **Menu shortcut** in Settings.

Between fetches, limitgauge checks in the background only to send warnings. The closer a limit
is to its threshold, the sooner the next check: every 60, 30, or 10 minutes. After a failed
fetch, the checks space out.
[ADR-0002](docs/adr/0002-fetch-on-open-and-headroom-polling.md) has the full rules.

## Set thresholds, colors, and the icon

<p align="center">
	<img src="docs/images/settings.png" width="400" alt="limitgauge Settings, Claude tab: the switch that shows Claude in the menu, warning thresholds for this week and Fable this week, and a bar color for each.">
	<img src="docs/images/icon-styles.png" width="400" alt="limitgauge Settings, General tab, with the menu bar icon picker open: Hourglass in circle, Hourglass, Drop in circle, Gauge, Bars, and Timer.">
</p>

Choose **Settings…** from the menu. The **General** tab sets:

- whether limitgauge sends notifications,
- the menu bar icon, from six styles, and whether it shows the red dot,
- a shortcut that opens and closes the menu from any app,
- whether limitgauge opens at login.

The **Claude**, **Codex**, and **Grok** tabs each set whether the provider shows in the menu,
warning thresholds, in percent, and the color of each bar. A bar follows your system accent
color until you pick another: click its color for presets, or type a hex code.

## Your token and the network

limitgauge reads Claude Code's OAuth access token with this command, the same one Claude Code
uses for the Keychain item:

	/usr/bin/security find-generic-password -s "Claude Code-credentials" -w

It sends the token only to `api.anthropic.com`, in the `Authorization` header of `GET`
requests to two endpoints:

| Endpoint | What limitgauge reads | How often |
|---|---|---|
| `/api/oauth/usage` | Your limits, credits, and the week's usage by product | On each fetch |
| `/api/oauth/profile` | Your plan name | At most once a day |

limitgauge makes no other network requests for Claude. With Grok on, it calls Cursor's server
([Codex and Grok](#codex-and-grok)). It keeps the token in memory only and never writes it to
disk or to the log. It never refreshes the token or changes the Keychain item. When the token
expires, the menu tells you to run `claude` in a terminal, which signs you in again.

Neither endpoint is part of Anthropic's documented API. Anthropic can change or remove them
without notice. Depending on the change, limitgauge then shows an error instead of numbers, or
a row goes missing from the menu with no error. See
[ADR-0001](docs/adr/0001-usage-endpoint-with-claude-code-token.md).

## Codex and Grok

With Codex on, limitgauge starts the Codex CLI's app server (`codex app-server`) and asks it
for your rate limits. Codex uses its own sign-in and makes its own requests; limitgauge never
reads Codex's credentials.

With Grok on, limitgauge reads the access token Cursor keeps in its settings database, without
changing it, and sends it to Cursor's usage endpoint at `api2.cursor.sh`. It never refreshes
the token. When Cursor's sign-in expires, the menu asks you to open Cursor. Like the Claude
endpoints, Cursor's is undocumented and can change without notice.

## What limitgauge stores

In its preferences, under `io.github.eladefrati.limitgauge`, limitgauge keeps its settings, the
last usage numbers, your plan name, and a record of the warnings it sent. The profile response
also holds your account email. limitgauge keeps only the plan name from it. It doesn't cache
responses, so no response reaches disk.

limitgauge logs failures to the macOS unified log, never the token or a response body. To watch
the log, run `make log`.

## Uninstall

1. In **Settings…**, turn off **Launch at login**.
2. Quit limitgauge from its menu.
3. Delete `/Applications/limitgauge.app`.
4. To delete its stored settings and numbers too, run
   `defaults delete io.github.eladefrati.limitgauge`.

## Develop

`make test` runs the tests. `make run` builds the app, quits a running limitgauge, and opens the
new build from `build/limitgauge.app`.

Run limitgauge only from its app bundle. `swift run` and `.build/release/limitgauge` crash at
launch, because Notification Center needs the bundle's identifier.

The [PRD](docs/PRD.md) describes what limitgauge is for and how it behaves. The
[ADRs](docs/adr/) record the decisions behind it.

## License

MIT. See [LICENSE](LICENSE).
