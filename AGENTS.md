# AGENTS.md

This file provides guidance to coding agents (Claude Code, opencode, Codex) when working with code in this repository. Claude Code reads it natively (v2.1.277+) as long as there is no CLAUDE.md; do not add one, keep everything here.

## What this is

`brave-cli`: a `brave` command that lets coding agents (Claude Code, opencode) drive the user's real Brave, used through the `brave-browser` skill. One Swift binary, no dependencies; it runs as a thin client plus an auto-started daemon. Forked in December 2026 from `safari-cli` (remote `upstream`, a local path; itself a fork of `safari-mcp`), which did the same for Safari. It talks to Brave only through the Brave CLI Bridge extension (`Extension/bridge`, Chromium Manifest V3, loaded unpacked), which is required. It is an independent project; do not copy code from Anthropic's Claude in Chrome extension, do not use its OAuth token or bridge, and keep "Claude" out of the product name.


Much of this file was written against Safari. Where a note names a browser quirk without saying it was seen in Brave, treat it as unverified here: the behaviour was kept as it was, and `make test-live` passes, but the reason given may not apply to Chromium.
`README.md` (English) and `README.tr.md` (Turkish) are the user-facing reference for setup, permissions and known limits. Keep them short and in step with each other.

## Commands

```bash
swift build -c release          # .build/release/brave (symlinked as /opt/homebrew/bin/brave)
make install                    # build + link binary and skill (Claude Code, opencode); make uninstall
make test                       # all checks, run locally (there is no CI): build, page-script syntax, smoke test
Tests/smoke.sh                  # CLI parser + daemon lifecycle test, needs no Brave permission
Tests/smoke.sh .build/debug/brave
make test-live                  # live checks in the real Brave (extension on; opens and closes its own background tabs)
brave --selftest                # pure-function checks (no Brave, no daemon); smoke.sh runs it
make install                    # also regenerates main.js, registers the native host and reloads the extension
brave --ext reload              # make Brave load the extension's files again
(cd Tests && python3 -m http.server 8765 --bind 127.0.0.1)   # serve the test pages
```

Run `swift test` for isolated WebKit, video, and file safety regressions. `Tests/smoke.sh` covers argument parsing (`brave --parse …` prints the tool call a command maps to), the daemon (start, restart for another build, stop) and `brave --selftest` (`SelfTest.swift`: checks of pure functions such as `topLevelReturn`, `ruleRegex`, `Rate.Rule`, `Client.split`). `Tests/live.sh` (`make test-live`, not part of `make test`) drives the user's real Brave through the shared daemon against the test pages, served on a free port. It opens background tabs and closes only those, exits 77 when the extension is not connected, and skips the route-lease checks when the extension's main.js predates leases; `LIVE_INTRUSIVE=1` adds `shot` and `--os` input, which bring Brave forward. The download checks run only when Brave's "Ask where to save each file" is off (read from the profile's `Preferences`): with it on, a download opens a save panel in front of the user. Run it after changing `PageAgent.swift` or `Tools*.swift`. `Tests/fixture.html` (form, dialogs, delayed element, table, fetch, and an iframe loading `Tests/frame.html`) is for manual checks with `tabs new`; `Tests/list.html?p=1` (paged table for `table`/`crawl`), `challenge.html` (a bot check that passes after 3 s) and `captcha.html` (one that never does) and `blocked.html` (a Cloudflare-style block page; it holds 127.0.0.1 until `rate 127.0.0.1 reset`) cover the newer verbs. Open it with `brave open http://127.0.0.1:8765/fixture.html`: the extension cannot reach `file://` pages, and brave refuses them. `route.html` loads `mock/app.js`, `mock/style.css` and `mock/pic.png`, which are missing until `route --global` mocks them. `brave --ext OP '{json}'` sends one raw op to the extension (e.g. `--ext sessionrules`; `"tab":"t3"` fills in a tab's address).

The page scripts are JS strings inside Swift (`source`, and `mainSource`, which becomes the extension's main.js); `make test` syntax-checks both. By hand:

```bash
awk '/static let source = #"""/{f=1;next} /^    """#/{f=0} f' Sources/brave/PageAgent.swift > /tmp/agent.js && node --check /tmp/agent.js
```

Drive it by hand: `brave help`, `brave status`, `brave open URL`, `brave t5 read`. Use `BRAVE_CLI_HOME=/tmp/x` (short path: the socket path must stay under 104 bytes) for a separate daemon, as the smoke test does.

A rebuild takes effect on the next command: the client sends its build id (path, size, mtime) and a daemon from another build answers `restart` and exits.

The page agent is injected once per document and never replaced, so a page that already carries `window.__smcp` keeps the old agent after a rebuild. Reload the page (or open a new tab) before judging a change to `PageAgent.swift`.

Refs (`e12`) are assigned in scan order and differ between page loads; never hard-code one in a test sequence, take it from a `read` in the same session.

Real-page behaviour can only be tested against the user's live Brave. Open your own tab with `brave open`, work only there, and close it afterwards; the user is browsing in the same window.

## Architecture

One backend: `ExtBrowser` (`Browser.swift`, over `Bridge.swift` to the extension). Every tab-targeted op takes a `TabRef` + `Expect` that the extension checks in the same step that acts. When the extension is not connected, `Bridge.call` throws a setup message (`downReason`), which every command shows. macOS-level helpers that no extension can replace stay: CGEvent input (`Input.swift`), ScreenCaptureKit and Accessibility (`Capture.swift`).

Request path: `main.swift` → `Commands.swift` → `CLI.swift` (argv → one `Tools` call: tool name + the same argument dictionary the MCP tools took; public verbs and help, with transport entry points in main.swift) → `Client.swift` (unix socket `~/.config/brave-cli/sock`, one JSON line each way; starts the daemon when it cannot connect, writes screenshot JPEGs to `$TMPDIR/brave-cli/` and prints their path; exit 0 / 1 tool error / 2 usage) → `Daemon.swift` (`brave --daemon`: flock on `daemon.lock` so only one runs, accept loop on a side thread, requests handled in order on the main queue, whose run loop must stay free when idle or macOS reports the process as "Not Responding"; replies are written on the connection's own thread, so a stopped client cannot block the others; 30 min idle exit; log in `daemon.log`; every 5 min, and at idle exit, `Tools.reap` closes tabs opened with `open` (`(agent)` in `tabs`) that no call named for 30 min, except `show`n ones and ones visible in a window that also holds the user's tabs (`close --agents` runs the same with no age limit); `BRAVE_CLI_REAP=<s>` shortens this for tests) → `Tools.swift` (the tools in `Tools.names`, the dispatcher and all stored state; the rest of `Tools` lives in extensions by area: `Tools+Tabs`, `+Frames`, `+Navigation`, `+Network` (routes, emulate, cookies), `+Actions` (act, wait, js, resize), `+Screenshot`; Swift extensions cannot hold stored properties, so new state goes into `Tools.swift`) → `Browser.swift` (`ExtBrowser` over `Bridge.swift` to the extension) → `PageAgent.swift` (JS that runs inside the page).

## Rules that must not break

- **Never act on the wrong tab.** Tabs are matched by Brave's tab id or the page agent's handle, never by position or guess; losing an id costs one `brave tabs`, adopting the wrong tab acts on the user's page.
- **Never report the previous page.** Navigation waits and `act` results must describe the page after the action.
- **Decide from structured values, never from result text**, which carries page-controlled names and values.
- **Page code stays bounded and invisible.** `mainSource` (the extension's `main.js`) runs on every page the user visits: everything it stores is capped, and the user's own pages keep native dialogs and console until the agent touches them. User code for `js` is embedded as a function body, never `eval`'d.
- **`--background` never raises Brave, switches tabs or sends OS events.** `--os` is the only way that does, and only when asked.
- **Owner names are labels, not a security boundary.** Never pass tab ids between profiles.
- **The usage log holds names, never values**: no option values, typed text, page content or full URLs.
- Generated files: `Extension/bridge/main.js` comes from `PageAgent.mainSource` via `Extension/gen.sh`; never edit it. Extension reply fields must not be named `id`.

## Where the details are

Read the matching file in `docs/dev/` before changing that area, and update it in the same commit:

| Area | File |
|---|---|
| Output, notes, `--json`, pacing, `table`, `crawl`, `state`, `pdf`, cookies, downloads, batch and MCP, usage log, `diff-shot`, metrics | `docs/dev/client.md` |
| Tab ids, `sync`, reconnects, private windows, owners, profiles, groups, AX and metrics probes | `docs/dev/tabs.md` |
| `PageAgent.swift`: scan, `md`, refs, `act`, keys, hover, dialogs, popups, frames; navigation waits; date and range fields | `docs/dev/page-agent.md` |
| WebSocket bridge, handshake, native host, user scripts, routes and mocks, `emulate`, `record`, extension ops | `docs/dev/extension.md` |
| CGEvent `--os` input, trusted input over the debugger, screenshots, video | `docs/dev/input-and-capture.md` |
| What Brave was measured doing (timers, Shields, debugger bar, downloads) | `docs/dev/brave-facts.md` |
| Agent test rounds with trusted input and what they found | `docs/dev/test-rounds.md` |
| Earlier rounds (safari-mcp, CLI) behind the READMEs' testing status | `docs/testing-history.md` |

## Skill

`Skill/brave-browser/SKILL.md` is the usage guide agents load for browser tasks (symlinked into `~/.claude/skills/` for Claude Code and `~/.config/opencode/skills/` for opencode; keep its wording agent-neutral). Keep it in step with `CLI.swift`: when a verb, option, default or result note changes, update the skill and `CLI.verbs` help too. Hints inside results (`--offset K`, `--full`, `--os`, `brave tabs`) use CLI syntax.

## Repository

Standing instructions from the owner (December 2026):

- Keep this file and `docs/dev/` current. Whenever behaviour, architecture, a measured browser fact or a limit changes, update the matching file in the same piece of work, not later. This file stays a short core that every session reads; details go into `docs/dev/`.
- Do not grow what agents always load. This file is read in full by every session here, and the skill's `SKILL.md` by every browser task. When adding a feature, a measurement or a lesson, put the details in the matching reference file (`docs/dev/*.md` for this repository, `Skill/brave-browser/references/*.md` for the skill) and add at most one line here or in `SKILL.md` that points to it, and only if an agent would otherwise not know to look. Add a new reference file when no existing one fits, and list it in "Where the details are" or in the skill's "Specific tasks". Keep this file under about 15 KB.
- Commit locally as you go. After each coherent, tested change (`make test` passing; `make test-live` when `PageAgent.swift`, `Tools*.swift`, `Cdp.swift` or the extension changed) make a local commit on the current branch without being asked. Push only when the owner asks.

GitHub remote `origin`: https://github.com/albayrakserdar8-gif/brave-cli (public; default branch `brave`). `upstream` is the safari-cli checkout this was forked from (push disabled), on branch `brave`. Keep the "Limits" / "Sınırlar" and "Testing status" / "Sınanma durumu" sections of both READMEs honest when behaviour changes.

## Design constraints

- Token cost is a primary goal. Nothing is sent per session except the skill's one-line description; the skill body (about 1,190 tokens) loads for browser tasks, and `Tests/smoke.sh` fails above 5000 chars. Details go into `Skill/brave-browser/references/*.md` (each under 4000 chars, read only when the skill's "Specific tasks" list points there); `SKILL.md` keeps only the rules, a quick start, the reading table, one-line core actions and the task index; details (result lines, waits, dialogs: `acting.md`; setup problems: `troubleshooting.md`) live in references. Results are terse lines that agents can pipe and filter, `read` is capped by `max_chars` with an `offset` continuation, and screenshots are opt-in JPEGs. Keep additions equally short.
- The binary has no dependencies and uses no Xcode-only APIs; it must keep building with Command Line Tools alone. Deployment target is macOS 14 (ScreenCaptureKit screenshot API). The extension is plain files: no build step beyond `gen.sh`.
- The client's stdout carries only the result; errors go to stderr (with `--json`, both go into the one object on stdout). The daemon never inherits the caller's stdout (the shell would wait for it) and is spawned as a child of the shell, not a launchd job, so its TCC permissions are the terminal's.

